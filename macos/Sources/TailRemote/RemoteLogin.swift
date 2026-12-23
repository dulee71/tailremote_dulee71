import CommonCrypto
import CryptoKit
import Darwin
import Foundation

/// 원격 접속 로그인: 접속 계정 + 비밀번호 + OTP. 접속받는 기기가 검사한다.
/// 규칙은 windows/host/RemoteLogin.cpp와 같게 유지한다.
final class RemoteLogin: @unchecked Sendable {
    /// LAN / VPN 직접 연결은 암호화되지 않은 HTTP라서 비밀번호와 OTP를 보낼 수 없다. 이 빌드에서는 끈다.
    static let directNetworkAllowed = false

    static let headerName = "X-TailRemote-Login"
    static let maxFailures = 5
    static let lockout: TimeInterval = 10 * 60
    static let idleGrace: TimeInterval = 5 * 60
    static let enrollmentWindow: TimeInterval = 10 * 60
    static let passwordIterations = 600_000
    static let minPasswordCharacters = 10
    static let recoveryCodeCount = 10
    private static let maxPeers = 256
    private static let maxLogins = 64

    struct Account: Equatable {
        var username = ""
        var salt = Data()
        var passwordHash = Data()
        var iterations = RemoteLogin.passwordIterations
        var otpSecret = Data()
        var recoveryHashes: [Data] = []
        var lastOtpStep: Int64 = 0
    }

    struct Storage {
        var load: () -> Account?
        /// nil이면 저장된 계정을 지운다.
        var save: (Account?) throws -> Void
    }

    enum Attempt: Equatable {
        case ok(token: String)
        case notConfigured
        /// 잠기기 전까지 남은 횟수
        case invalid(remaining: Int)
        case otpUsed
        case locked(retryAfter: Int)
        case failed
    }

    enum EnrollError: String, Error {
        case username = "errUser"
        case password = "errPassword"
        case expired = "errExpired"
        case otp = "errOtp"
        case failed = "errFailed"
    }

    struct Enrollment {
        /// Base32
        let secret: String
        /// otpauth://
        let uri: String
    }

    private struct Failures {
        var count = 0
        var last: TimeInterval = 0
        var lockedUntil: TimeInterval?
    }

    private struct ActiveLogin {
        let id: UInt64
        let tokenHash: Data
        let peer: String
        var lastSeen: TimeInterval
    }

    private let now: () -> TimeInterval
    private let unixTime: () -> TimeInterval
    private let iterations: Int
    /// 비밀번호 계산을 한 번에 하나로 묶어 동시 시도로 횟수 제한을 피하지 못하게 한다.
    private let queue = DispatchQueue(label: "com.reddawn.tailremote.remote-login", qos: .userInitiated)
    private let lock = NSLock()
    private var storage: Storage?
    private var account: Account?
    private var pending: (account: Account, since: TimeInterval)?
    private var failures: [String: Failures] = [:]
    private var logins: [ActiveLogin] = []
    private var nextID: UInt64 = 1

    init(
        now: @escaping () -> TimeInterval = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
        unixTime: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        iterations: Int = RemoteLogin.passwordIterations
    ) {
        self.now = now
        self.unixTime = unixTime
        self.iterations = iterations
    }

    func attach(_ storage: Storage) {
        let loaded = storage.load()
        lock.withLock {
            self.storage = storage
            account = loaded
        }
    }

    /// 등록된 접속 계정. 없으면 nil이고, 그동안에는 원격 접속을 모두 거부한다.
    var username: String? { lock.withLock { account?.username } }

    // MARK: - 로그인

    /// peer는 접속해 오는 tailnet 기기 하나를 가리키는 값이다.
    func login(peer: String, username: String, password: String, otp: String) async -> Attempt {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.attempt(peer: peer, username: username, password: password, otp: otp)) }
        }
    }

    private func attempt(peer: String, username: String, password: String, otp: String) -> Attempt {
        enum Start { case refused(Attempt), check(Account) }
        let start: Start = lock.withLock {
            guard let account else { return .refused(.notConfigured) }
            let time = now()
            prune(time)
            let wait = lockedSeconds(peer, time)
            return wait > 0 ? .refused(.locked(retryAfter: wait)) : .check(account)
        }
        let known: Account
        switch start {
        case .refused(let attempt): return attempt
        case .check(let account): known = account
        }

        // 아이디가 틀려도 같은 계산을 해서 걸리는 시간으로 아이디를 알아내지 못하게 한다.
        let derived = Self.derive(password, salt: known.salt, iterations: known.iterations) ?? Data()
        let userOK = Self.sameBytes(Data(Self.normalizedName(username).utf8), Data(known.username.utf8))
        let passwordOK = Self.sameBytes(derived, known.passwordHash)

        let code = Self.normalizedCode(otp)
        var step: Int64?
        var recoveryIndex: Int?
        if Self.isOtp(code) {
            step = Self.matchingStep(secret: known.otpSecret, code: code, unixTime: unixTime())
        } else if code.utf8.count == 16 {
            let hash = Self.sha256(code)
            for (index, saved) in known.recoveryHashes.enumerated() where Self.sameBytes(hash, saved) {
                recoveryIndex = index
            }
        }
        // 한 번 쓴 OTP는 다시 받지 않는다. 다른 값이 모두 맞을 때만 알려 주고 실패로 세지 않는다.
        if userOK, passwordOK, let step, step <= known.lastOtpStep { return .otpUsed }

        let accepted = userOK && passwordOK && (step != nil || recoveryIndex != nil)
        let token = accepted ? Self.hex(Self.randomBytes(32)) : ""
        if accepted && token.isEmpty { return .failed }

        return lock.withLock {
            let time = now()
            // 계산하는 사이에 계정이 바뀌었으면 옛 값으로 통과시키지 않는다.
            guard var next = account, next.salt == known.salt else { return .notConfigured }
            guard accepted else { return recordFailure(peer, time) }

            if let step { next.lastOtpStep = step }
            else if let recoveryIndex { next.recoveryHashes.remove(at: recoveryIndex) }
            do { try storage?.save(next) } catch {
                // 복구 코드는 지운 사실을 저장하지 못하면 다시 쓰일 수 있으므로 받지 않는다.
                if step == nil { return .failed }
            }
            account = next
            failures[peer] = nil
            if logins.count >= Self.maxLogins,
               let oldest = logins.indices.min(by: { logins[$0].lastSeen < logins[$1].lastSeen }) {
                logins.remove(at: oldest)
            }
            logins.append(ActiveLogin(id: nextID, tokenHash: Self.sha256(token), peer: peer, lastSeen: time))
            nextID += 1
            return .ok(token: token)
        }
    }

    /// lock을 잡은 상태에서 부른다.
    private func recordFailure(_ peer: String, _ time: TimeInterval) -> Attempt {
        if failures[peer] == nil, failures.count >= Self.maxPeers,
           let oldest = failures.min(by: { $0.value.last < $1.value.last })?.key {
            failures[oldest] = nil
        }
        var entry = failures[peer] ?? Failures()
        entry.count += 1
        entry.last = time
        let locked = entry.count >= Self.maxFailures
        if locked { entry.lockedUntil = time + Self.lockout }
        failures[peer] = entry
        return locked ? .locked(retryAfter: Int(Self.lockout)) : .invalid(remaining: Self.maxFailures - entry.count)
    }

    /// lock을 잡은 상태에서 부른다.
    private func lockedSeconds(_ peer: String, _ time: TimeInterval) -> Int {
        guard let until = failures[peer]?.lockedUntil, until > time else { return 0 }
        return Int((until - time).rounded(.up))
    }

    /// lock을 잡은 상태에서 부른다.
    private func prune(_ time: TimeInterval) {
        failures = failures.filter { _, entry in
            if let until = entry.lockedUntil { return until > time }
            return time - entry.last < Self.lockout
        }
        logins.removeAll { time - $0.lastSeen >= Self.idleGrace }
    }

    func lockedSeconds(peer: String) -> Int {
        lock.withLock { lockedSeconds(peer, now()) }
    }

    /// 유효하면 로그인 번호를 돌려주고 마지막 사용 시각을 갱신한다.
    func validate(_ token: String?, peer: String) -> UInt64? {
        guard let token, token.utf8.count == 64 else { return nil }
        let hash = Self.sha256(token)
        return lock.withLock {
            let time = now()
            guard account != nil, let index = logins.firstIndex(where: {
                $0.peer == peer && time - $0.lastSeen < Self.idleGrace && Self.sameBytes($0.tokenHash, hash)
            }) else { return nil }
            logins[index].lastSeen = time
            return logins[index].id
        }
    }

    func hasActiveLogin(peer: String) -> Bool {
        lock.withLock {
            let time = now()
            return account != nil && logins.contains { $0.peer == peer && time - $0.lastSeen < Self.idleGrace }
        }
    }

    /// 화면 전송이 살아 있는 동안 로그인을 유지한다.
    func keepAlive(_ id: UInt64) {
        lock.withLock {
            guard let index = logins.firstIndex(where: { $0.id == id }) else { return }
            logins[index].lastSeen = now()
        }
    }

    func isAlive(_ id: UInt64) -> Bool {
        lock.withLock { logins.contains { $0.id == id } }
    }

    func logout(_ token: String?, peer: String) -> UInt64? {
        guard let id = validate(token, peer: peer) else { return nil }
        lock.withLock { logins.removeAll { $0.id == id } }
        return id
    }

    // MARK: - 계정 등록

    func beginEnrollment(username: String, password: String, deviceName: String) async -> Result<Enrollment, EnrollError> {
        await withCheckedContinuation { cont in
            queue.async {
                cont.resume(returning: self.startEnrollment(username: username, password: password, deviceName: deviceName))
            }
        }
    }

    private func startEnrollment(username: String, password: String, deviceName: String) -> Result<Enrollment, EnrollError> {
        let name = Self.normalizedName(username)
        guard !name.isEmpty, name.utf8.count <= 48,
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return .failure(.username)
        }
        guard password.unicodeScalars.count >= Self.minPasswordCharacters, password.utf8.count <= 1024 else {
            return .failure(.password)
        }
        var next = Account()
        next.username = name
        next.iterations = iterations
        next.salt = Self.randomBytes(16)
        next.otpSecret = Self.randomBytes(20)
        guard !next.salt.isEmpty, !next.otpSecret.isEmpty,
              let hash = Self.derive(password, salt: next.salt, iterations: iterations) else {
            return .failure(.failed)
        }
        next.passwordHash = hash

        let secret = Self.base32(next.otpSecret)
        let device = Self.percentEncoded(String(deviceName.prefix(32)))
        let label = "otpauth://totp/TailRemote:" + Self.percentEncoded(name)
        let query = "?secret=\(secret)&issuer=TailRemote"
        let suffix = device.isEmpty ? "" : "%40" + device
        // QR 코드가 너무 촘촘해지면 기기 이름을 뺀다.
        let uri = label + ((label + suffix + query).utf8.count <= 270 ? suffix : "") + query
        lock.withLock { pending = (next, now()) }
        return .success(Enrollment(secret: secret, uri: uri))
    }

    /// 성공하면 계정을 저장하고 복구 코드를 돌려준다. 예전 로그인은 모두 끝난다.
    func confirmEnrollment(otp: String) -> Result<[String], EnrollError> {
        let raw = (0..<Self.recoveryCodeCount).map { _ in Self.base32(Self.randomBytes(10)) }
        guard raw.allSatisfy({ $0.count == 16 }) else { return .failure(.failed) }
        let code = Self.normalizedCode(otp)
        return lock.withLock {
            guard let waiting = pending, now() - waiting.since < Self.enrollmentWindow else {
                pending = nil
                return .failure(.expired)
            }
            guard Self.isOtp(code),
                  let step = Self.matchingStep(secret: waiting.account.otpSecret, code: code, unixTime: unixTime()) else {
                return .failure(.otp)
            }
            var next = waiting.account
            // 등록할 때 쓴 번호로 바로 한 번 로그인할 수 있게 한 단계 앞까지만 막는다.
            next.lastOtpStep = step - 1
            next.recoveryHashes = raw.map(Self.sha256)
            do { try storage?.save(next) } catch { return .failure(.failed) }
            account = next
            pending = nil
            revokeAll()
            return .success(raw.map(Self.grouped))
        }
    }

    func cancelEnrollment() {
        lock.withLock { pending = nil }
    }

    func removeAccount() throws {
        try lock.withLock {
            try storage?.save(nil)
            account = nil
            pending = nil
            revokeAll()
        }
    }

    /// lock을 잡은 상태에서 부른다.
    private func revokeAll() {
        logins.removeAll()
        failures.removeAll()
    }
}

// MARK: - 계산 도우미

extension RemoteLogin {
    private static let otpPeriod: Double = 30

    static func otpCode(secret: Data, step: Int64) -> String {
        let message = withUnsafeBytes(of: step.bigEndian) { Data($0) }
        let mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: secret)))
        let offset = Int(mac[19] & 15)
        let number = mac[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let digits = String(number % 1_000_000)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }

    static func otpStep(at unixTime: TimeInterval) -> Int64 { Int64((unixTime / otpPeriod).rounded(.down)) }

    private static func matchingStep(secret: Data, code: String, unixTime: TimeInterval) -> Int64? {
        let current = otpStep(at: unixTime)
        var matched: Int64?
        for step in (current - 1)...(current + 1)
        where sameBytes(Data(otpCode(secret: secret, step: step).utf8), Data(code.utf8)) {
            matched = step
        }
        return matched
    }

    static func derive(_ password: String, salt: Data, iterations: Int) -> Data? {
        // 같은 한글도 조합 방식이 다르면 다른 비밀번호가 된다. 웹 화면과 똑같이 NFC로 맞춘다.
        let secret = password.precomposedStringWithCanonicalMapping.utf8.map { CChar(bitPattern: $0) }
        guard !secret.isEmpty, secret.count <= 1024 else { return nil }
        let saltBytes = [UInt8](salt)
        var out = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &out, out.count
        )
        return status == Int32(kCCSuccess) ? Data(out) : nil
    }

    static func sha256(_ text: String) -> Data { Data(SHA256.hash(data: Data(text.utf8))) }

    private static func sameBytes(_ a: Data, _ b: Data) -> Bool {
        guard !a.isEmpty, a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// 실패하면 빈 값
    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        return SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess ? Data(bytes) : Data()
    }

    private static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    /// 숫자 6자리(OTP) 또는 복구 코드 16자를 같은 모양으로 맞춘다.
    private static func normalizedCode(_ raw: String) -> String {
        String(raw.prefix(64).filter { $0 != " " && $0 != "-" && $0 != "\t" }).uppercased()
    }

    private static func isOtp(_ code: String) -> Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }

    static func grouped(_ text: String) -> String {
        stride(from: 0, to: text.count, by: 4)
            .map { String(text.dropFirst($0).prefix(4)) }
            .joined(separator: "-")
    }

    private static func percentEncoded(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func base32(_ data: Data) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer & 0xFF) << 8 | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[Int(buffer >> UInt32(bits) & 31)])
            }
        }
        if bits > 0 { out.append(alphabet[Int(buffer << UInt32(5 - bits) & 31)]) }
        return out
    }

    static func hex(_ data: Data) -> String {
        let digits = Array("0123456789abcdef")
        return String(data.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] })
    }

    static func data(hex: String) -> Data? {
        let bytes = Array(hex.utf8)
        guard !bytes.isEmpty, bytes.count % 2 == 0 else { return nil }
        var out = Data(capacity: bytes.count / 2)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            guard let high = Character(UnicodeScalar(bytes[index])).hexDigitValue,
                  let low = Character(UnicodeScalar(bytes[index + 1])).hexDigitValue else { return nil }
            out.append(UInt8(high << 4 | low))
        }
        return out
    }
}

// MARK: - 저장

extension RemoteLogin.Storage {
    private static let key = "remoteLogin"

    /// settings.json의 "remoteLogin" 항목. 파일은 이 사용자만 읽을 수 있다(0600).
    static func settings(at url: URL = SettingsStore.defaultURL) -> Self {
        Self(
            load: { decode(SettingsStore.readDictionary(from: url)[key] as? [String: Any]) },
            save: { account in
                try SettingsStore.update(at: url) { root in
                    if let account { root[key] = encode(account) } else { root.removeValue(forKey: key) }
                }
            }
        )
    }

    private static func encode(_ account: RemoteLogin.Account) -> [String: Any] {
        [
            "username": account.username,
            "salt": RemoteLogin.hex(account.salt),
            "passwordHash": RemoteLogin.hex(account.passwordHash),
            "iterations": account.iterations,
            "otpSecret": RemoteLogin.hex(account.otpSecret),
            "lastOtpStep": account.lastOtpStep,
            "recoveryHashes": account.recoveryHashes.map(RemoteLogin.hex)
        ]
    }

    private static func decode(_ saved: [String: Any]?) -> RemoteLogin.Account? {
        guard let saved,
              let username = saved["username"] as? String, !username.isEmpty,
              let iterations = JSONObject.int(saved, "iterations"), (1...10_000_000).contains(iterations),
              let salt = (saved["salt"] as? String).flatMap(RemoteLogin.data(hex:)),
              let hash = (saved["passwordHash"] as? String).flatMap(RemoteLogin.data(hex:)), hash.count == 32,
              let secret = (saved["otpSecret"] as? String).flatMap(RemoteLogin.data(hex:)), secret.count >= 16 else {
            return nil
        }
        return RemoteLogin.Account(
            username: username, salt: salt, passwordHash: hash, iterations: iterations, otpSecret: secret,
            recoveryHashes: (saved["recoveryHashes"] as? [String] ?? []).compactMap(RemoteLogin.data(hex:)).filter { $0.count == 32 },
            lastOtpStep: Int64(JSONObject.int(saved, "lastOtpStep") ?? 0)
        )
    }
}
