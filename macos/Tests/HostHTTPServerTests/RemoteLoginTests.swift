import AppKit
import Foundation
import XCTest
@testable import TailRemote

private let testUser = "dulee"
private let testPassword = "correct horse battery"

private func decodeBase32(_ text: String) -> Data {
    let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    var out = Data()
    var buffer: UInt32 = 0
    var bits = 0
    for character in text {
        buffer = (buffer & 0xFF) << 5 | UInt32(alphabet.firstIndex(of: character)!)
        bits += 5
        if bits >= 8 {
            bits -= 8
            out.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
        }
    }
    return out
}

private func currentCode(_ secret: String) -> String {
    RemoteLogin.otpCode(secret: decodeBase32(secret), step: RemoteLogin.otpStep(at: Date().timeIntervalSince1970))
}

/// 시계와 저장소를 바꿔 끼운 로그인 모듈
final class LoginFixture: @unchecked Sendable {
    let time = Locked<TimeInterval>(1000)
    let clock = Locked<TimeInterval>(1_700_000_000)
    let stored = Locked<RemoteLogin.Account?>(nil)
    let failSave = Locked(false)
    private(set) var recovery: [String] = []
    lazy var login: RemoteLogin = makeLogin()

    func makeLogin() -> RemoteLogin {
        let login = RemoteLogin(
            now: { [time] in time.value }, unixTime: { [clock] in clock.value }, iterations: 1000
        )
        login.attach(.init(load: { [stored] in stored.value }, save: { [stored, failSave] account in
            if failSave.value { throw SocketFailure("save") }
            stored.value = account
        }))
        return login
    }

    func code(_ offset: Int64 = 0) -> String {
        RemoteLogin.otpCode(secret: stored.value!.otpSecret, step: RemoteLogin.otpStep(at: clock.value) + offset)
    }

    func enroll() async throws {
        let begun = try await login.beginEnrollment(username: testUser, password: testPassword, deviceName: "Mac").get()
        let step = RemoteLogin.otpStep(at: clock.value)
        recovery = try login.confirmEnrollment(otp: RemoteLogin.otpCode(secret: decodeBase32(begun.secret), step: step)).get()
    }

    func attempt(_ peer: String = "a", user: String = testUser, password: String = testPassword, otp: String) async -> RemoteLogin.Attempt {
        await login.login(peer: peer, username: user, password: password, otp: otp)
    }

    func signIn(_ peer: String = "a", otp: String) async throws -> String {
        guard case .ok(let token) = await attempt(peer, otp: otp) else { throw SocketFailure("sign in") }
        return token
    }
}

/// 이미 로그인한 원격 기기. HTTP 시험에서 쓴다.
struct SignedInLogin {
    let remote: RemoteLogin
    let token: String

    init(peers: [String]) async throws {
        let fixture = LoginFixture()
        try await fixture.enroll()
        remote = fixture.login
        token = try await fixture.signIn(peers[0], otp: fixture.code())
    }
}

final class RemoteLoginTests: XCTestCase {
    func testOtpVectors() {
        // RFC 6238 부록 B (SHA1, 8자리 값의 뒤 6자리)
        let secret = Data("12345678901234567890".utf8)
        for (time, code) in [(59.0, "287082"), (1_111_111_109, "081804"), (1_234_567_890, "005924"), (20_000_000_000, "353130")] {
            XCTAssertEqual(RemoteLogin.otpCode(secret: secret, step: RemoteLogin.otpStep(at: time)), code)
        }
        XCTAssertEqual(RemoteLogin.base32(secret), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        XCTAssertEqual(decodeBase32(RemoteLogin.base32(secret)), secret)
        XCTAssertEqual(RemoteLogin.data(hex: "00ff10"), Data([0, 255, 16]))
        XCTAssertNil(RemoteLogin.data(hex: "0g"))
        XCTAssertNil(RemoteLogin.data(hex: "abc"))
        // RFC 7914 11절의 PBKDF2-HMAC-SHA256 값(앞 32바이트)
        XCTAssertEqual(
            RemoteLogin.derive("passwd", salt: Data("salt".utf8), iterations: 1).map(RemoteLogin.hex),
            "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"
        )
        // 같은 한글은 조합 방식이 달라도 같은 비밀번호다.
        let composed = "비밀번호".precomposedStringWithCanonicalMapping
        let decomposed = "비밀번호".decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(composed.utf8), Array(decomposed.utf8))
        XCTAssertEqual(
            RemoteLogin.derive(composed, salt: Data([1]), iterations: 2),
            RemoteLogin.derive(decomposed, salt: Data([1]), iterations: 2)
        )
    }

    func testEnrollmentAndStorage() async throws {
        let f = LoginFixture()
        let unset = await f.attempt(otp: "123456")
        XCTAssertEqual(unset, .notConfigured)
        func begin(_ user: String, _ password: String) async -> RemoteLogin.EnrollError? {
            guard case .failure(let error) = await f.login.beginEnrollment(username: user, password: password, deviceName: "Mac") else { return nil }
            return error
        }
        let badUser = await begin("  ", testPassword), badPassword = await begin(testUser, "short")
        let longUser = await begin(String(repeating: "가", count: 17), testPassword)
        let korean = await begin(testUser, "비밀번호열글자입니다")
        XCTAssertEqual(badUser, .username)
        XCTAssertEqual(longUser, .username)
        XCTAssertEqual(badPassword, .password)
        XCTAssertNil(korean)
        XCTAssertEqual(f.login.confirmEnrollment(otp: "abc").failure, .otp)
        f.time.withLock { $0 += RemoteLogin.enrollmentWindow }
        XCTAssertEqual(f.login.confirmEnrollment(otp: "123456").failure, .expired)
        XCTAssertNil(f.login.username)

        let begun = try await f.login.beginEnrollment(username: testUser, password: testPassword, deviceName: "거실 맥북").get()
        XCTAssertTrue(begun.uri.hasPrefix("otpauth://totp/TailRemote:dulee%40%EA"))
        XCTAssertTrue(begun.uri.contains("secret=" + begun.secret))
        let otp = RemoteLogin.otpCode(secret: decodeBase32(begun.secret), step: RemoteLogin.otpStep(at: f.clock.value))
        f.failSave.value = true
        XCTAssertEqual(f.login.confirmEnrollment(otp: otp).failure, .failed)
        XCTAssertNil(f.login.username)
        f.failSave.value = false

        try await f.enroll()
        XCTAssertEqual(f.recovery.count, RemoteLogin.recoveryCodeCount)
        XCTAssertTrue(f.recovery.allSatisfy { $0.range(of: "^([A-Z2-7]{4}-){3}[A-Z2-7]{4}$", options: .regularExpression) != nil })

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-login-\(UUID())/settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try SettingsStore.writeDictionary(["other": 1], to: url)
        let storage = RemoteLogin.Storage.settings(at: url)
        XCTAssertNil(storage.load())
        try storage.save(f.stored.value)
        XCTAssertEqual(storage.load(), f.stored.value)
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(raw.contains(testPassword) || raw.contains(f.recovery[0].replacingOccurrences(of: "-", with: "")))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        try storage.save(nil)
        XCTAssertNil(storage.load())
        XCTAssertEqual(SettingsStore.readDictionary(from: url)["other"] as? Int, 1)
    }

    func testLoginLifetime() async throws {
        let f = LoginFixture()
        try await f.enroll()
        let token = try await f.signIn(otp: f.code())
        XCTAssertEqual(token.count, 64)
        let id = try XCTUnwrap(f.login.validate(token, peer: "a"))
        XCTAssertNil(f.login.validate(token, peer: "b"))
        XCTAssertNil(f.login.validate(String(repeating: "0", count: 64), peer: "a"))
        XCTAssertNil(f.login.validate(nil, peer: "a"))
        XCTAssertTrue(f.login.hasActiveLogin(peer: "a"))
        XCTAssertFalse(f.login.hasActiveLogin(peer: "b"))

        // 같은 번호를 다시 쓰면 거절하되 실패로 세지 않는다.
        for _ in 0...RemoteLogin.maxFailures {
            let used = await f.attempt(otp: f.code())
            XCTAssertEqual(used, .otpUsed)
        }
        _ = try await f.signIn(otp: f.code(1))
        let far = await f.attempt(otp: f.code(3))
        XCTAssertEqual(far, .invalid(remaining: 4))

        // 요청이나 화면 전송이 없으면 5분 뒤 끝난다.
        f.time.withLock { $0 += RemoteLogin.idleGrace - 1 }
        XCTAssertEqual(f.login.validate(token, peer: "a"), id)
        f.time.withLock { $0 += RemoteLogin.idleGrace * 3 }
        f.login.keepAlive(id)
        XCTAssertEqual(f.login.validate(token, peer: "a"), id)
        f.time.withLock { $0 += RemoteLogin.idleGrace }
        XCTAssertNil(f.login.validate(token, peer: "a"))

        f.clock.withLock { $0 += 120 }
        let again = try await f.signIn(otp: f.code())
        XCTAssertNotNil(f.login.logout(again, peer: "a"))
        XCTAssertNil(f.login.validate(again, peer: "a"))
    }

    func testFiveFailuresLockForTenMinutes() async throws {
        let f = LoginFixture()
        try await f.enroll()
        let results = [
            await f.attempt(user: "other", otp: f.code()),
            await f.attempt(password: "wrong password", otp: f.code()),
            await f.attempt(otp: f.code(5)),
            await f.attempt(password: "", otp: ""),
            await f.attempt(password: "wrong password", otp: "")
        ]
        XCTAssertEqual(results, [
            .invalid(remaining: 4), .invalid(remaining: 3), .invalid(remaining: 2), .invalid(remaining: 1),
            .locked(retryAfter: 600)
        ])
        // 잠긴 동안에는 맞는 값도 받지 않고, 잠금 시간도 늘어나지 않는다.
        f.time.withLock { $0 += 60 }
        let during = await f.attempt(otp: f.code())
        XCTAssertEqual(during, .locked(retryAfter: 540))
        XCTAssertEqual(f.login.lockedSeconds(peer: "a"), 540)
        XCTAssertEqual(f.login.lockedSeconds(peer: "b"), 0)
        _ = try await f.signIn("b", otp: f.code())
        f.time.withLock { $0 += 540 }
        f.clock.withLock { $0 += 600 }
        let after = await f.attempt(otp: "")
        XCTAssertEqual(after, .invalid(remaining: 4))
        _ = try await f.signIn(otp: f.code())
        let reset = await f.attempt(otp: "")
        XCTAssertEqual(reset, .invalid(remaining: 4))

        // 동시에 여러 번 보내도 5회를 넘겨 확인하지 않는다.
        let burst = await withTaskGroup(of: RemoteLogin.Attempt.self, returning: [RemoteLogin.Attempt].self) { group in
            for _ in 0..<12 { group.addTask { await f.attempt("c", password: "wrong password", otp: "") } }
            var all: [RemoteLogin.Attempt] = []
            for await one in group { all.append(one) }
            return all
        }
        let invalid = burst.filter { if case .invalid = $0 { return true } else { return false } }
        XCTAssertEqual(invalid.count, 4)
    }

    func testRecoveryCodesAndRevocation() async throws {
        let f = LoginFixture()
        try await f.enroll()
        f.failSave.value = true
        let unsaved = await f.attempt(otp: f.recovery[0])
        XCTAssertEqual(unsaved, .failed)
        f.failSave.value = false
        let first = try await f.signIn(otp: f.recovery[0].lowercased())
        XCTAssertEqual(f.stored.value?.recoveryHashes.count, RemoteLogin.recoveryCodeCount - 1)
        let reused = await f.attempt(otp: f.recovery[0])
        XCTAssertEqual(reused, .invalid(remaining: 4))

        // 앱을 다시 켜도 쓴 OTP는 다시 받지 않는다.
        _ = try await f.signIn(otp: f.code())
        let reloaded = f.makeLogin()
        XCTAssertEqual(reloaded.username, testUser)
        let replay = await reloaded.login(peer: "a", username: testUser, password: testPassword, otp: f.code())
        XCTAssertEqual(replay, .otpUsed)

        try await f.enroll()
        XCTAssertNil(f.login.validate(first, peer: "a"))
        try f.login.removeAccount()
        XCTAssertNil(f.login.username)
        XCTAssertNil(f.stored.value)
    }

    // MARK: - HTTP

    func testRemoteRequestsNeedLogin() async throws {
        let f = LoginFixture()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-login-http-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("<html><script></script></html>".utf8).write(to: root.appendingPathComponent("index.html"))
        let node = try XCTUnwrap(TSAccess.Node(dictionary: [
            "ID": "n1", "HostName": "viewer", "DNSName": "viewer.ts.net.", "OS": "macOS", "Online": true,
            "TailscaleIPs": ["100.64.0.99", "fd7a::99"]
        ]))
        let host = await MainActor.run { () -> HostController in
            let host = HostController(login: f.login)
            host.access = TSAccess(url: URL(string: "https://mac.ts.net:7443")!, addresses: ["100.64.0.10"], peers: [node])
            return host
        }
        let server = HostHTTPServer(
            webRoot: root, port: 0,
            handler: { await host.handle($0) },
            createUpload: { _, _, _, _, _, _ in throw SocketFailure("unused") },
            downloadLookup: { _ in nil },
            remoteGate: { path, token, ip in await host.authorizeRemote(path: path, token: token, clientIP: ip) },
            tailscaleProxyVerifier: { _, _, _ in true }
        )
        await server.setRemoteURL(URL(string: "https://mac.ts.net:7443"))
        let task = Task { try await server.run() }
        defer { task.cancel() }
        try await server.waitUntilListening()
        let bound = await server.listeningPort
        let port = try XCTUnwrap(bound)

        func send(_ method: String, _ path: String, ip: String = "100.64.0.99", token: String? = nil, body: [String: Any]? = nil) throws -> WireResponse {
            let client = try TCPClient(port: port)
            let data = try body.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
            var head = "\(method) \(path) HTTP/1.1\r\nHost: mac.ts.net:7443\r\nX-Forwarded-For: \(ip)\r\nConnection: close\r\nContent-Length: \(data.count)\r\n"
            if method != "GET" { head += "Origin: https://mac.ts.net:7443\r\n" }
            if let token { head += "\(RemoteLogin.headerName): \(token)\r\n" }
            try client.write(head + "\r\n")
            if !data.isEmpty { try client.write(data) }
            return try client.response()
        }
        func form(_ otp: String, password: String = testPassword) -> [String: Any] {
            ["username": testUser, "password": password, "otp": otp]
        }

        // 등록 전: 화면 파일과 기기 찾기만 열려 있고 나머지는 모두 막힌다.
        let page = try send("GET", "/")
        XCTAssertEqual(page.status, 200)
        XCTAssertFalse(String(decoding: page.body, as: UTF8.self).contains("__trInitialStatus"))
        XCTAssertEqual(try send("GET", "/api/device").status, 200)
        XCTAssertEqual(try send("GET", "/api/control-state").status, 200)
        XCTAssertEqual(try send("GET", "/api/login").json["configured"] as? Bool, false)
        let closed = try send("GET", "/api/status")
        XCTAssertEqual(closed.status, 401)
        XCTAssertEqual(closed.json["code"] as? String, "login-not-configured")
        XCTAssertEqual(closed.json["authRequired"] as? Bool, true)

        try await f.enroll()
        for (method, path) in [
            ("GET", "/api/status"), ("GET", "/api/peers"), ("GET", "/api/clipboard"), ("POST", "/api/clipboard"),
            ("POST", "/api/offer"), ("POST", "/api/displays"), ("POST", "/api/files/upload"),
            ("GET", "/api/files/download?token=x"), ("POST", "/api/update/install"), ("DELETE", "/api/sessions/x"),
            ("GET", "/api/unknown")
        ] {
            let refused = try send(method, path)
            XCTAssertEqual(refused.status, 401, path)
            XCTAssertEqual(refused.json["code"] as? String, "login-required", path)
        }
        let foreign = try send("POST", "/api/login", body: ["username": testUser])
        XCTAssertEqual(foreign.status, 400)

        let wrong = try send("POST", "/api/login", body: form("000", password: "wrong password"))
        XCTAssertEqual(wrong.status, 401)
        XCTAssertEqual(wrong.json["code"] as? String, "login-invalid")
        XCTAssertEqual(wrong.json["remaining"] as? Int, 4)

        let ok = try send("POST", "/api/login", body: form(f.code()))
        XCTAssertEqual(ok.status, 200)
        let token = try XCTUnwrap(ok.json["token"] as? String)
        XCTAssertEqual(try send("GET", "/api/login", token: token).json["authenticated"] as? Bool, true)
        XCTAssertEqual(try send("GET", "/api/clipboard", token: token).status, 200)
        // 같은 기기의 IPv6 주소에서도 같은 로그인이다. 다른 기기에서는 쓸 수 없다.
        XCTAssertEqual(try send("GET", "/api/clipboard", ip: "fd7a::99", token: token).status, 200)
        XCTAssertEqual(try send("GET", "/api/clipboard", ip: "100.64.0.50", token: token).status, 401)
        XCTAssertEqual(try send("GET", "/api/files/download?token=x").status, 404)
        let offer = try send("POST", "/api/offer", token: token, body: [:])
        XCTAssertEqual(offer.status, 400)
        // 원격에서는 LAN 직접 연결도, 공식 업데이트 설치도 켤 수 없다.
        XCTAssertEqual(try send("POST", "/api/direct", token: token, body: ["enabled": true]).status, 403)
        XCTAssertEqual(try send("POST", "/api/update/install", token: token, body: [:]).status, 409)

        XCTAssertEqual(try send("POST", "/api/logout", token: token).status, 200)
        XCTAssertEqual(try send("GET", "/api/clipboard", token: token).status, 401)

        // 5회 틀리면 IPv4와 IPv6를 바꿔 가며 시도해도 10분 잠긴다.
        for index in 0..<4 {
            let miss = try send("POST", "/api/login", ip: index % 2 == 0 ? "100.64.0.99" : "fd7a::99", body: form(""))
            XCTAssertEqual(miss.json["remaining"] as? Int, 4 - index)
        }
        let locked = try send("POST", "/api/login", body: form(""))
        XCTAssertEqual(locked.status, 429)
        XCTAssertEqual(locked.json["code"] as? String, "login-locked")
        XCTAssertEqual(locked.json["retryAfter"] as? Int, 600)
        XCTAssertEqual(locked.headers["retry-after"], "600")
        XCTAssertEqual(try send("GET", "/api/login").json["retryAfter"] as? Int, 600)
        await server.stop()
    }

    @MainActor
    func testDirectAccessCannotBeTurnedOn() async throws {
        let host = HostController()
        host.directConfig = DirectNetworkConfig(enabled: false, port: 7444, token: "")
        let response = await host.handle(HostRequest(
            method: "POST", path: "/api/direct", body: Data("{\"enabled\":true}".utf8),
            local: true, direct: false, directToken: nil, clientIP: nil, hostHeader: nil
        ))
        XCTAssertEqual(response.status, 403)
        XCTAssertFalse(host.directConfig.enabled)
        XCTAssertFalse(AppUpdater.shared.officialUpdates)
    }

    // MARK: - 화면

    @MainActor
    private func makeModel(_ login: RemoteLogin) -> HubViewModel {
        HubViewModel(
            host: HostController(login: login), onSyncTailnet: { $0() }, onOpenPeer: { _ in },
            onPeersUpdated: { _ in }, readRecent: { [:] }
        )
    }

    @MainActor
    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("시간 초과: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// 보이는 글자가 잘리거나 창 밖으로 나가지 않는지 확인한다. TAILREMOTE_TEST_SHOTS가 있으면 그림도 남긴다.
    @MainActor
    private func checkLayout(_ view: NSView, _ name: String) throws {
        view.layoutSubtreeIfNeeded()
        func visit(_ child: NSView) {
            guard !child.isHiddenOrHasHiddenAncestor else { return }
            let frame = child.convert(child.bounds, to: view)
            XCTAssertTrue(view.bounds.insetBy(dx: -1, dy: -1).contains(frame), "\(name): \(type(of: child)) \(frame)이 \(view.bounds) 밖")
            if let label = child as? NSTextField, !label.isEditable, !label.stringValue.isEmpty, !label.isSelectable || label.maximumNumberOfLines == 0 {
                let needed = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.bounds.width, height: 10_000))
                XCTAssertLessThanOrEqual(needed.height, label.bounds.height + 1, "\(name): 글자 높이 잘림 \(label.stringValue)")
                XCTAssertLessThanOrEqual(needed.width, label.bounds.width + 1, "\(name): 글자 너비 잘림 \(label.stringValue)")
            }
            child.subviews.forEach(visit)
        }
        visit(view)
        guard let folder = ProcessInfo.processInfo.environment["TAILREMOTE_TEST_SHOTS"],
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testSetupWindowAndAccountTab() async throws {
        _ = NSApplication.shared
        let saved = AppLanguage.shared.overrideCode
        defer { AppLanguage.shared.overrideCode = saved }

        for code in ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es", "pt"] {
            AppLanguage.shared.overrideCode = code
            let login = RemoteLogin(iterations: 1000)
            let model = makeModel(login)
            XCTAssertEqual(model.shareTab, .account, "등록 전에는 접속 계정 탭부터 보인다")
            let hub = HubViewController(model: model)
            hub.view.frame = NSRect(x: 0, y: 0, width: HubTheme.windowWidth, height: HubTheme.maxAutoHeight)
            model.performBatch { model.screenRecording = true; model.accessibility = true }
            XCTAssertFalse(hub.loginCard.view.isHidden)
            XCTAssertTrue(hub.loginCard.removeButton.isHidden)
            try checkLayout(hub.view, "\(code)-1-tab")

            var finished = false
            let setup = LoginSetupController(model: model) { finished = true }
            let content = try XCTUnwrap(setup.window.contentView)
            setup.userField.stringValue = testUser
            setup.passwordField.stringValue = testPassword
            setup.againField.stringValue = "different password"
            setup.submit()
            XCTAssertEqual(setup.errorLabel.stringValue, AppLanguage.t("login.errMismatch"))
            try checkLayout(content, "\(code)-2-mismatch")
            setup.passwordField.stringValue = "short"
            setup.againField.stringValue = "short"
            setup.submit()
            try await waitUntil("짧은 비밀번호 안내") { !setup.isWaiting }
            XCTAssertEqual(setup.errorLabel.stringValue, AppLanguage.t("login.errPassword"))

            setup.passwordField.stringValue = testPassword
            setup.againField.stringValue = testPassword
            setup.submit()
            try await waitUntil("QR 단계") { setup.step == .otp }
            XCTAssertEqual(setup.passwordField.stringValue, "")
            let secret = try XCTUnwrap(setup.enrollment?.secret)
            XCTAssertNotNil(QRCodeImage.make(from: try XCTUnwrap(setup.enrollment?.uri)))
            setup.otpField.stringValue = "12"
            setup.submit()
            XCTAssertEqual(setup.errorLabel.stringValue, AppLanguage.t("login.errOtp"))
            try checkLayout(content, "\(code)-3-otp")

            setup.otpField.stringValue = currentCode(secret)
            setup.submit()
            XCTAssertEqual(setup.step, .recovery)
            XCTAssertNil(setup.enrollment)
            XCTAssertEqual(model.loginUsername, testUser)
            XCTAssertEqual(setup.codesLabel.stringValue.split(separator: "\n").count, 5)
            setup.cancel()
            XCTAssertFalse(finished, "복구 코드 화면은 완료로만 닫힌다")
            try checkLayout(content, "\(code)-4-recovery")
            // 코드가 줄 끝에서 끊기면 잘못 옮겨 적게 된다.
            let oneLine = setup.codesLabel.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000))
            XCTAssertLessThanOrEqual(oneLine.width, setup.codesLabel.bounds.width, "복구 코드가 한 줄에 들어가지 않는다")
            setup.submit()
            XCTAssertTrue(finished)
            XCTAssertFalse(hub.loginCard.removeButton.isHidden)
            try checkLayout(hub.view, "\(code)-5-registered")
            try model.removeLoginAccount()
            XCTAssertNil(login.username)
        }
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
