#include "HostInternal.h"
#include "Tailnet.h"
#include <algorithm>

namespace tv::host_detail {
std::string loginPeerKey(HostState& state, const Req& r) {
    const std::string ip = peerIP(r);
    std::lock_guard lock(state.mutex);
    if (std::find(state.net.selfIps.begin(), state.net.selfIps.end(), ip) != state.net.selfIps.end()) return "self";
    // 한 기기가 IPv4와 IPv6 주소를 번갈아 써서 횟수 제한을 두 배로 늘리지 못하게 기기 단위로 센다.
    for (const auto& peer : state.net.peers) {
        if (!peer.id.empty() && std::find(peer.ips.begin(), peer.ips.end(), ip) != peer.ips.end())
            return "peer:" + peer.id;
    }
    return "ip:" + ip;
}

void replyLoginError(Res& res, std::string_view code, std::string_view msg, int status, int remaining, int retryAfter) {
    if (retryAfter > 0) res.set_header("Retry-After", std::to_string(retryAfter));
    auto doc = MutJsonDoc::object();
    doc.root().set("error", msg).set("code", code).set("authRequired", true);
    if (remaining > 0) doc.root().set("remaining", remaining);
    if (retryAfter > 0) doc.root().set("retryAfter", retryAfter);
    reply(res, doc, status);
}

bool requireRemoteLogin(const Req& r, Res& res, HostState& state) {
    if (!r.path.starts_with("/api/") || login::isPublicApiPath(r.path)) return true;
    const auto peer = loginPeerKey(state, r);
    // 내려받기 링크는 헤더를 붙일 수 없다. 파일마다 만드는 임의 토큰과 그 기기의 로그인 여부로 확인한다.
    const bool ok = r.path == "/api/files/download"
        ? state.login.hasActiveLogin(peer)
        : state.login.validate(r.get_header_value(login::kLoginHeader), peer) != 0;
    if (ok) return true;
    if (state.login.configured()) {
        replyLoginError(res, "login-required", "Sign in to connect.", 401);
    } else {
        replyLoginError(res, "login-not-configured", "Set up the remote access account on this device first.", 401);
    }
    return false;
}

void endRemoteSessions(HostState& state, uint64_t loginId) {
    std::vector<std::shared_ptr<Session>> ended;
    {
        std::lock_guard lock(state.mutex);
        for (auto it = state.sessions.begin(); it != state.sessions.end(); ) {
            if (!it->second.direct && (loginId == 0 || it->second.loginId == loginId)) {
                ended.push_back(std::move(it->second.session));
                it = state.sessions.erase(it);
            } else {
                ++it;
            }
        }
    }
    // 세션은 잠금 밖에서 정리한다.
}

void registerLoginRoutes(http::Server& srv, HostState& state) {
    srv.Get("/api/login", [&state](const Req& r, Res& res) {
        const auto peer = loginPeerKey(state, r);
        auto doc = MutJsonDoc::object();
        doc.root().set("configured", state.login.configured())
                  .set("authenticated", state.login.validate(r.get_header_value(login::kLoginHeader), peer) != 0)
                  .set("retryAfter", state.login.lockedForSec(peer))
                  .set("name", deviceName());
        reply(res, doc);
    });
    srv.Post("/api/login", [&state](const Req& r, Res& res) {
        auto bodyDoc = parseBody(r.body);
        auto body = bodyDoc.root();
        if (!body.isObject() || !body["username"].isString() || !body["password"].isString() || !body["otp"].isString()) {
            return replyError(res, "Expected username, password, and otp", 400);
        }
        const auto attempt = state.login.login(loginPeerKey(state, r), body.str("username"), body.str("password"),
                                               body.str("otp"));
        switch (attempt.result) {
        case login::LoginResult::Ok: {
            auto doc = MutJsonDoc::object();
            doc.root().set("ok", true).set("token", attempt.token);
            return reply(res, doc);
        }
        case login::LoginResult::NotConfigured:
            return replyLoginError(res, "login-not-configured", "Set up the remote access account on this device first.", 401);
        case login::LoginResult::Invalid:
            return replyLoginError(res, "login-invalid", "The account, password, or code is incorrect.", 401, attempt.remaining);
        case login::LoginResult::OtpUsed:
            return replyLoginError(res, "login-otp-used", "That code was already used. Wait for the next one.", 401);
        case login::LoginResult::Locked:
            return replyLoginError(res, "login-locked", "Too many failed attempts. Try again later.", 429, 0, attempt.retryAfterSec);
        case login::LoginResult::Failed:
            break;
        }
        replyError(res, "Could not sign in.", 500);
    });
    srv.Post("/api/logout", [&state](const Req& r, Res& res) {
        const auto id = state.login.logout(r.get_header_value(login::kLoginHeader), loginPeerKey(state, r));
        if (id != 0) endRemoteSessions(state, id);
        replyEmpty(res);
    });

    // 계정 관리는 이 기기의 앱 화면에서만 한다.
    srv.Get("/api/login/account", [&state](const Req& r, Res& res) {
        if (!state.local(r)) return replyError(res, "Local access required.", 403);
        auto doc = MutJsonDoc::object();
        doc.root().set("configured", state.login.configured()).set("username", state.login.username());
        reply(res, doc);
    });
    auto enrollError = [](Res& res, login::EnrollError error) {
        std::string_view code = "enroll-failed", msg = "Could not save the remote access account.";
        int status = 400;
        switch (error) {
        case login::EnrollError::Username: code = "enroll-username"; msg = "Enter an account name of up to 48 characters."; break;
        case login::EnrollError::Password: code = "enroll-password"; msg = "Use a password of at least 10 characters."; break;
        case login::EnrollError::Expired:  code = "enroll-expired"; msg = "Setup timed out. Start again."; break;
        case login::EnrollError::Otp:      code = "enroll-otp"; msg = "The code is incorrect."; break;
        default: status = 500; break;
        }
        auto doc = MutJsonDoc::object();
        doc.root().set("error", msg).set("code", code);
        reply(res, doc, status);
    };
    srv.Post("/api/login/enroll", [&state, enrollError](const Req& r, Res& res) {
        if (!state.local(r)) return replyError(res, "Local access required.", 403);
        auto bodyDoc = parseBody(r.body);
        auto body = bodyDoc.root();
        if (!body.isObject()) return replyError(res, "Expected username and password", 400);
        const auto started = state.login.beginEnrollment(body.str("username"), body.str("password"), deviceName());
        if (started.error != login::EnrollError::None) return enrollError(res, started.error);
        auto doc = MutJsonDoc::object();
        doc.root().set("secret", started.secret).set("uri", started.uri);
        reply(res, doc);
    });
    srv.Post("/api/login/confirm", [&state, enrollError](const Req& r, Res& res) {
        if (!state.local(r)) return replyError(res, "Local access required.", 403);
        auto bodyDoc = parseBody(r.body);
        auto body = bodyDoc.root();
        const auto done = state.login.confirmEnrollment(body.isObject() ? body.str("otp") : std::string{});
        if (done.error != login::EnrollError::None) return enrollError(res, done.error);
        endRemoteSessions(state, 0);
        auto doc = MutJsonDoc::object();
        auto codes = doc.root().addArr("recoveryCodes");
        for (const auto& code : done.recoveryCodes) codes.push(code);
        reply(res, doc);
    });
    srv.Delete("/api/login/account", [&state](const Req& r, Res& res) {
        if (!state.local(r)) return replyError(res, "Local access required.", 403);
        std::string err;
        if (!state.login.removeAccount(&err))
            return replyError(res, err.empty() ? "Could not remove the remote access account." : err, 500);
        endRemoteSessions(state, 0);
        replyEmpty(res);
    });
}
} // namespace tv::host_detail
