#include <winsock2.h>
#include <ws2tcpip.h>
#include "HostInternal.h"
#include "SettingsStore.h"
#include <atomic>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <string>
#include <thread>
#include <vector>

using namespace tv;
using namespace tv::host_detail;

#define CHECK(cond)                                                              \
    do {                                                                         \
        if (!(cond)) {                                                           \
            std::fprintf(stderr, "FAIL: %s (%s:%d)\n", #cond, __FILE__, __LINE__); \
            return 1;                                                            \
        }                                                                        \
    } while (0)

namespace {

struct HttpReply {
    int status = 0;
    std::string headers;
    std::string body;
};

HttpReply rawRequest(int port, const std::string& method, const std::string& path,
                     const std::string& hostHeader,
                     const std::vector<std::pair<std::string, std::string>>& extraHeaders = {},
                     const std::string& body = {}) {
    HttpReply out;
    SOCKET fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (fd == INVALID_SOCKET) return out;

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(static_cast<uint16_t>(port));
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);
    if (connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) != 0) {
        closesocket(fd);
        return out;
    }

    std::string req = method + " " + path + " HTTP/1.1\r\n"
                      "Host: " + hostHeader + "\r\n"
                      "Connection: close\r\n";
    for (const auto& [k, v] : extraHeaders) {
        req += k + ": " + v + "\r\n";
    }
    if (!body.empty()) {
        req += "Content-Length: " + std::to_string(body.size()) + "\r\n";
    }
    req += "\r\n" + body;

    size_t sent = 0;
    while (sent < req.size()) {
        int n = send(fd, req.data() + sent, static_cast<int>(req.size() - sent), 0);
        if (n <= 0) break;
        sent += static_cast<size_t>(n);
    }

    std::string raw;
    char buf[4096];
    for (;;) {
        int n = recv(fd, buf, sizeof(buf), 0);
        if (n <= 0) break;
        raw.append(buf, static_cast<size_t>(n));
    }
    closesocket(fd);

    const size_t sep = raw.find("\r\n\r\n");
    if (sep == std::string::npos) return out;
    out.headers = raw.substr(0, sep);
    out.body = raw.substr(sep + 4);
    const size_t sp1 = out.headers.find(' ');
    if (sp1 != std::string::npos) {
        out.status = std::atoi(out.headers.c_str() + sp1 + 1);
    }
    return out;
}

} // namespace

int main() {
    HostState state;
    state.test = false;
    state.localKey = settings::generateLocalKey();
    state.net.authority = "win.ts.net:7443";
    state.net.selfIps = {"100.64.0.10"};
    TailnetPeer viewerPeer;
    viewerPeer.id = "viewer-phone";
    viewerPeer.name = "Phone";
    viewerPeer.dns = "phone.ts.net";
    viewerPeer.os = "iOS";
    viewerPeer.online = true;
    viewerPeer.ips = {"100.64.0.99"};
    state.net.peers.push_back(viewerPeer);

    state.directCfg.enabled = true;
    state.directCfg.token = "A3K9M7";

    std::atomic<bool> trustedProxy{true};
    state.tailscaleProxyVerifier = [&](int, int) { return trustedProxy.load(); };

    http::Server mainSrv;
    CHECK(mainSrv.wsaOk());
    const int mainPort = mainSrv.bind_to_any_port("127.0.0.1");
    CHECK(mainPort > 0);
    state.port = mainPort;
    state.localHost = "127.0.0.1:" + std::to_string(mainPort);
    state.local = [&](const Req& r) {
        if (r.get_header_value("Host") != state.localHost || r.has_header("X-Forwarded-For")) return false;
        return constantTimeEqual(r.get_header_value("X-TailRemote-Local"), state.localKey);
    };

    ProgressiveDiscovery progDisc;
    std::atomic<bool> quitting{false};
    registerTailnetAuth(mainSrv, state);
    registerLoginRoutes(mainSrv, state);
    registerPeersRoute(mainSrv, state, progDisc, quitting);
    mainSrv.Get("/api/status", [](const Req&, Res& res) { replyEmpty(res); });
    mainSrv.Get("/api/device", [](const Req&, Res& res) { replyEmpty(res); });
    mainSrv.Get("/api/files/download", [](const Req&, Res& res) { replyEmpty(res); });
    mainSrv.Post("/api/settings", [&](const Req& r, Res& res) {
        if (!state.local(r)) return replyError(res, "Local settings required", 403);
        auto doc = MutJsonDoc::object();
        doc.root().set("ok", true);
        reply(res, doc);
    });

    http::Server directSrv;
    CHECK(directSrv.wsaOk());
    const int directPort = directSrv.bind_to_any_port("127.0.0.1");
    CHECK(directPort > 0);
    registerDirectAuth(directSrv, state);
    registerPeersRoute(directSrv, state, progDisc, quitting);

    std::thread mainThread([&] { mainSrv.listen_after_bind(); });
    std::thread directThread([&] { directSrv.listen_after_bind(); });

    int rc = 0;
    do {
        // 1. Local panel request -> 200
        auto rLocal = rawRequest(mainPort, "GET", "/api/peers", state.localHost,
                                 {{"X-TailRemote-Local", state.localKey}});
        auto localJson = JsonDoc::parse(rLocal.body);
        if (rLocal.status != 200 || !localJson || !localJson.root().isArray()) {
            std::fprintf(stderr, "FAIL: local /api/peers status=%d body=%s\n", rLocal.status, rLocal.body.c_str());
            rc = 1;
            break;
        }

        // 2. 원격 로그인: 등록 전에는 거부하고, 로그인한 기기만 받는다.
        const std::string viewer = "100.64.0.99";
        auto remote = [&](const std::string& method, const std::string& path, const std::string& ip,
                          const std::string& token = {}, const std::string& body = {}) {
            std::vector<std::pair<std::string, std::string>> h{{"X-Forwarded-For", ip},
                                                               {"Origin", "https://win.ts.net:7443"}};
            if (!token.empty()) h.push_back({"X-TailRemote-Login", token});
            return rawRequest(mainPort, method, path, "win.ts.net:7443", h, body);
        };
        auto localCall = [&](const std::string& method, const std::string& path, const std::string& body = {}) {
            return rawRequest(mainPort, method, path, state.localHost,
                              {{"X-TailRemote-Local", state.localKey}, {"Origin", "http://" + state.localHost}}, body);
        };
        auto expect = [&](const HttpReply& got, int status, const char* needle, const char* what) {
            if (got.status == status && got.body.find(needle) != std::string::npos) return true;
            std::fprintf(stderr, "FAIL: %s status=%d body=%s\n", what, got.status, got.body.c_str());
            rc = 1;
            return false;
        };
        if (!expect(remote("GET", "/api/status", viewer), 401, "login-not-configured", "status before setup")) break;
        if (!expect(remote("GET", "/api/device", viewer), 200, "{}", "device before login")) break;
        if (!expect(remote("GET", "/api/login", viewer), 200, "\"configured\":false", "login info")) break;
        // 계정 관리는 원격에서 못 한다.
        if (!expect(remote("POST", "/api/login/enroll", viewer, {}, "{}"), 401, "login-", "remote enroll")) break;

        auto started = localCall("POST", "/api/login/enroll", R"({"username":"dulee","password":"correct horse battery"})");
        if (!expect(started, 200, "otpauth://", "enroll")) break;
        std::string secret;
        {
            const std::string text = JsonDoc::parse(started.body).root().str("secret");
            uint32_t buffer = 0;
            int bits = 0;
            for (char c : text) {
                buffer = (buffer << 5) | static_cast<uint32_t>(c >= 'A' ? c - 'A' : c - '2' + 26);
                bits += 5;
                if (bits >= 8) { bits -= 8; secret.push_back(static_cast<char>((buffer >> bits) & 0xFF)); }
            }
        }
        const auto step = static_cast<int64_t>(std::time(nullptr) / 30);
        auto otpBody = [&](int64_t offset) { return "{\"otp\":\"" + login::otpAt(secret, step + offset) + "\"}"; };
        if (!expect(localCall("POST", "/api/login/confirm", R"({"otp":"x"})"), 400, "enroll-otp", "bad confirm")) break;
        if (!expect(localCall("POST", "/api/login/confirm", otpBody(0)), 200, "recoveryCodes", "confirm")) break;
        if (!expect(remote("GET", "/api/status", viewer), 401, "login-required", "status without login")) break;
        if (!expect(remote("GET", "/api/files/download?token=x", viewer), 401, "login-required", "download")) break;

        auto credentials = [&](const std::string& password, int64_t offset) {
            return "{\"username\":\"dulee\",\"password\":\"" + password + "\",\"otp\":\"" +
                   login::otpAt(secret, step + offset) + "\"}";
        };
        auto signedIn = remote("POST", "/api/login", viewer, {}, credentials("correct horse battery", 0));
        if (!expect(signedIn, 200, "\"token\"", "login")) break;
        const std::string token = JsonDoc::parse(signedIn.body).root().str("token");
        if (!expect(remote("GET", "/api/status", viewer, token), 200, "{}", "status after login")) break;
        if (!expect(remote("GET", "/api/files/download?token=x", viewer), 200, "{}", "download after login")) break;
        if (!expect(remote("GET", "/api/status", "100.64.0.10", token), 401, "login-required", "token on another device")) break;
        if (!expect(remote("GET", "/api/login/account", viewer, token), 403, "Local access", "remote account")) break;

        // 5회 실패하면 10분 잠기고, 맞는 값도 받지 않는다. 다른 기기의 로그인은 그대로다.
        const std::string other = "100.64.0.10";
        bool lockOk = true;
        for (int i = 0; i < 4 && lockOk; ++i)
            lockOk = expect(remote("POST", "/api/login", other, {}, credentials("wrong password", 1)), 401, "\"remaining\"", "wrong password");
        if (!lockOk) break;
        auto lockedReply = remote("POST", "/api/login", other, {}, credentials("wrong password", 1));
        if (!expect(lockedReply, 429, "\"retryAfter\":600", "lockout")) break;
        if (lockedReply.headers.find("Retry-After: 600") == std::string::npos) { std::fputs("FAIL: Retry-After\n", stderr); rc = 1; break; }
        if (!expect(remote("POST", "/api/login", other, {}, credentials("correct horse battery", 1)), 429, "login-locked", "locked")) break;

        // Tailscale-authenticated, signed-in remote request -> 200
        auto rTailnet = remote("GET", "/api/peers", viewer, token);
        auto tailnetJson = JsonDoc::parse(rTailnet.body);
        if (rTailnet.status != 200 || !tailnetJson || !tailnetJson.root().isArray() || rTailnet.body != rLocal.body) {
            std::fprintf(stderr, "FAIL: tailnet /api/peers status=%d body=%s\n", rTailnet.status, rTailnet.body.c_str());
            rc = 1;
            break;
        }

        // 3. Direct Network authenticated request -> 403
        auto rDirectAuth = rawRequest(directPort, "GET", "/api/peers",
                                      "127.0.0.1:" + std::to_string(directPort),
                                      {{"Cookie", "tr_direct=" + state.directCfg.token}});
        if (rDirectAuth.status != 403) {
            std::fprintf(stderr, "FAIL: direct auth /api/peers status=%d\n", rDirectAuth.status);
            rc = 1;
            break;
        }

        // 4. Direct Network unauthenticated request -> 401/403
        auto rDirectUnauth = rawRequest(directPort, "GET", "/api/peers",
                                        "127.0.0.1:" + std::to_string(directPort));
        if (rDirectUnauth.status != 401 && rDirectUnauth.status != 403) {
            std::fprintf(stderr, "FAIL: direct unauth /api/peers status=%d\n", rDirectUnauth.status);
            rc = 1;
            break;
        }

        // 5. Unauthenticated / untrusted remote requests on main listener -> 403
        auto rNoXff = rawRequest(mainPort, "GET", "/api/peers", "win.ts.net:7443");
        auto rWrongHost = rawRequest(mainPort, "GET", "/api/peers", "other.ts.net:7443",
                                     {{"X-Forwarded-For", "100.64.0.99"}});
        auto rUnknownIp = rawRequest(mainPort, "GET", "/api/peers", "win.ts.net:7443",
                                     {{"X-Forwarded-For", "100.64.0.200"}});
        auto rFunnel = rawRequest(mainPort, "GET", "/api/peers", "win.ts.net:7443",
                                  {{"X-Forwarded-For", "100.64.0.99"}, {"Tailscale-Funnel-Request", "?1"}});
        trustedProxy.store(false);
        auto rUntrustedProxy = rawRequest(mainPort, "GET", "/api/peers", "win.ts.net:7443",
                                          {{"X-Forwarded-For", "100.64.0.99"}});
        trustedProxy.store(true);
        if (rNoXff.status != 403 || rWrongHost.status != 403 || rUnknownIp.status != 403 ||
            rFunnel.status != 403 || rUntrustedProxy.status != 403) {
            std::fprintf(stderr, "FAIL: unauth checks %d %d %d %d %d\n",
                         rNoXff.status, rWrongHost.status, rUnknownIp.status,
                         rFunnel.status, rUntrustedProxy.status);
            rc = 1;
            break;
        }

        // 6. Local-only admin route remains 403 for Tailscale remote viewer
        auto rRemoteSettings = rawRequest(mainPort, "POST", "/api/settings", "win.ts.net:7443",
                                          {{"X-Forwarded-For", "100.64.0.99"},
                                           {"X-TailRemote-Login", token},
                                           {"Origin", "https://win.ts.net:7443"},
                                           {"Content-Type", "application/json"}},
                                          "{}");
        if (rRemoteSettings.status != 403) {
            std::fprintf(stderr, "FAIL: remote /api/settings status=%d\n", rRemoteSettings.status);
            rc = 1;
            break;
        }

        // 7. 계정을 지우면 로그인이 바로 끊긴다.
        if (!expect(localCall("DELETE", "/api/login/account"), 200, "{}", "remove account")) break;
        if (!expect(remote("GET", "/api/status", viewer, token), 401, "login-not-configured", "after removal")) break;
    } while (false);

    quitting.store(true);
    mainSrv.stop();
    directSrv.stop();
    mainThread.join();
    directThread.join();
    if (progDisc.worker.joinable()) progDisc.worker.join();

    if (rc == 0) std::puts("test_peers_auth: PASS");
    return rc;
}
