import Foundation

struct LoginRequired: Error {}

extension HostController {
    /// 로그인하기 전에도 열려 있어야 하는 원격 API(기기 찾기, 연결 방향 확인, 깨우기, 로그인).
    private static let publicPaths: Set<String> = [
        "/api/login", "/api/logout", "/api/device", "/api/control-state", "/api/wake"
    ]

    /// 한 기기가 IPv4와 IPv6 주소를 번갈아 써서 횟수 제한을 두 배로 늘리지 못하게 기기 단위로 센다.
    func loginPeerKey(_ clientIP: String?) -> String {
        let ip = Self.normalizeClientIP(clientIP) ?? ""
        if access?.addresses.contains(where: { $0.lowercased() == ip }) == true { return "self" }
        let node = access?.peers.first { $0.TailscaleIPs?.contains { $0.lowercased() == ip } == true }
        return node.map { "peer:" + $0.ID } ?? "ip:" + ip
    }

    private func keepStreamingLogins() {
        for id in media.loginIDs { login.keepAlive(id) }
    }

    /// 원격 요청을 받아도 되면 nil, 아니면 거절 응답을 돌려준다.
    func authorizeRemote(path: String, token: String?, clientIP: String?) -> HostResponse? {
        guard path.hasPrefix("/api/"), !Self.publicPaths.contains(path) else { return nil }
        keepStreamingLogins()
        let peer = loginPeerKey(clientIP)
        // 내려받기 링크는 헤더를 붙일 수 없다. 파일마다 만드는 임의 토큰과 그 기기의 로그인 여부로 확인한다.
        let allowed = path == "/api/files/download"
            ? login.hasActiveLogin(peer: peer)
            : login.validate(token, peer: peer) != nil
        return allowed ? nil : loginRequiredResponse()
    }

    func loginRequiredResponse() -> HostResponse {
        login.username == nil
            ? Self.loginError("login-not-configured", "Set up the remote access account on this device first.")
            : Self.loginError("login-required", "Sign in to connect.")
    }

    private static func loginError(
        _ code: String, _ message: String, status: Int = 401, remaining: Int? = nil, retryAfter: Int? = nil
    ) -> HostResponse {
        var fields: [String: Any] = ["error": message, "code": code, "authRequired": true]
        if let remaining { fields["remaining"] = remaining }
        if let retryAfter { fields["retryAfter"] = retryAfter }
        let headers = retryAfter.map { ["Retry-After": String($0)] } ?? [:]
        return (try? .json(fields, status: status, extraHeaders: headers))
            ?? .error(message, status: status, code: code, authRequired: true, extraHeaders: headers)
    }

    func handleLoginRoute(_ req: HostRequest) async throws -> HostResponse? {
        guard !req.direct else { return nil }
        switch (req.method, req.path) {
        case ("GET", "/api/login"):
            keepStreamingLogins()
            let peer = loginPeerKey(req.clientIP)
            return try .json([
                "configured": login.username != nil,
                "authenticated": login.validate(req.loginToken, peer: peer) != nil,
                "retryAfter": login.lockedSeconds(peer: peer),
                "name": deviceName
            ] as [String: Any])
        case ("POST", "/api/login"):
            keepStreamingLogins()
            let body = try JSONObject.decode(req.body)
            guard let username = body["username"] as? String,
                  let password = body["password"] as? String,
                  let otp = body["otp"] as? String else {
                throw PlatformError("Expected username, password, and otp", status: 400)
            }
            let attempt = await login.login(
                peer: loginPeerKey(req.clientIP), username: username, password: password, otp: otp
            )
            switch attempt {
            case .ok(let token):
                return try .json(["ok": true, "token": token] as [String: Any])
            case .notConfigured:
                return loginRequiredResponse()
            case .invalid(let remaining):
                return Self.loginError("login-invalid", "The account, password, or code is incorrect.", remaining: remaining)
            case .otpUsed:
                return Self.loginError("login-otp-used", "That code was already used. Wait for the next one.")
            case .locked(let retryAfter):
                return Self.loginError(
                    "login-locked", "Too many failed attempts. Try again later.", status: 429, retryAfter: retryAfter
                )
            case .failed:
                throw PlatformError("Could not sign in.", status: 500)
            }
        case ("POST", "/api/logout"):
            if let id = login.logout(req.loginToken, peer: loginPeerKey(req.clientIP)) {
                media.endLoginSessions(id)
            }
            return try .json([:] as [String: String])
        default:
            return nil
        }
    }

    /// 계정을 바꾸거나 지우면 원격 연결을 모두 끊는다.
    func confirmLoginEnrollment(otp: String) -> Result<[String], RemoteLogin.EnrollError> {
        let result = login.confirmEnrollment(otp: otp)
        if case .success = result { media.endLoginSessions(nil) }
        return result
    }

    func removeLoginAccount() throws {
        try login.removeAccount()
        media.endLoginSessions(nil)
    }
}
