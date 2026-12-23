#include "RemoteLogin.h"
#include <atomic>
#include <cstdio>
#include <string>
#include <thread>
#include <vector>

using namespace tv::login;

#define CHECK(cond)                                                              \
    do {                                                                         \
        if (!(cond)) {                                                           \
            std::fprintf(stderr, "FAIL: %s (%s:%d)\n", #cond, __FILE__, __LINE__); \
            return 1;                                                            \
        }                                                                        \
    } while (0)

namespace {
constexpr const char* kUser = "dulee";
constexpr const char* kPassword = "correct horse battery";

struct Fixture {
    uint64_t ms = 1000;
    int64_t sec = 1700000000;
    Account stored;
    bool hasStored = false;
    bool failSave = false;
    std::vector<std::string> recovery;
    RemoteLogin login{[this] { return ms; }, [this] { return sec; }};

    Fixture() { login.attach(storage()); }
    Storage storage() {
        return {[this](Account& a) { if (hasStored) a = stored; return hasStored; },
                [this](const Account* a, std::string*) {
                    if (failSave) return false;
                    hasStored = a != nullptr;
                    if (a) stored = *a;
                    return true;
                }};
    }
    std::string code(int64_t offset = 0) const { return otpAt(stored.otpSecret, sec / 30 + offset); }
    std::string wrongCode() const {
        for (int i = 0;; ++i) {
            std::string c = std::to_string(100000 + i);
            if (c != code(-1) && c != code(0) && c != code(1)) return c;
        }
    }
    bool enroll() {
        auto e = login.beginEnrollment(kUser, kPassword, "PC");
        if (e.error != EnrollError::None) return false;
        std::string secret = decode(e.secret);
        auto c = login.confirmEnrollment(otpAt(secret, sec / 30));
        recovery = c.recoveryCodes;
        return c.error == EnrollError::None;
    }
    static std::string decode(const std::string& text) {
        std::string out;
        uint32_t buffer = 0;
        int bits = 0;
        for (char c : text) {
            buffer = (buffer << 5) | static_cast<uint32_t>(c >= 'A' ? c - 'A' : c - '2' + 26);
            bits += 5;
            if (bits >= 8) { bits -= 8; out.push_back(static_cast<char>((buffer >> bits) & 0xFF)); }
        }
        return out;
    }
};

int testVectors() {
    // RFC 6238 부록 B (SHA1, 8자리 값의 뒤 6자리)
    const std::string secret = "12345678901234567890";
    CHECK(otpAt(secret, 59 / 30) == "287082");
    CHECK(otpAt(secret, 1111111109 / 30) == "081804");
    CHECK(otpAt(secret, 1234567890 / 30) == "005924");
    CHECK(otpAt(secret, 20000000000LL / 30) == "353130");
    CHECK(base32Encode(secret) == "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ");
    std::string raw;
    CHECK(fromHex("00ff10", raw) && raw.size() == 3 && toHex(raw) == "00ff10");
    CHECK(!fromHex("0g", raw) && !fromHex("abc", raw));
    return 0;
}

int testEnrollment() {
    Fixture f;
    CHECK(!f.login.configured());
    CHECK(f.login.login("a", kUser, kPassword, "123456").result == LoginResult::NotConfigured);
    CHECK(f.login.beginEnrollment("  ", kPassword, "PC").error == EnrollError::Username);
    CHECK(f.login.beginEnrollment(kUser, "short", "PC").error == EnrollError::Password);
    CHECK(f.login.beginEnrollment(kUser, "비밀번호열글자입니다", "PC").error == EnrollError::None);
    CHECK(f.login.confirmEnrollment("abc").error == EnrollError::Otp);
    f.ms += kEnrollmentMs;
    CHECK(f.login.confirmEnrollment("123456").error == EnrollError::Expired);
    CHECK(!f.login.configured() && !f.hasStored);

    auto e = f.login.beginEnrollment(kUser, kPassword, "거실 PC");
    CHECK(e.uri.rfind("otpauth://totp/TailRemote:dulee%40%EA", 0) == 0);
    CHECK(e.uri.find("secret=" + e.secret) != std::string::npos);
    f.failSave = true;
    CHECK(f.login.confirmEnrollment(otpAt(Fixture::decode(e.secret), f.sec / 30)).error == EnrollError::Failed);
    CHECK(!f.login.configured());
    f.failSave = false;

    CHECK(f.enroll());
    CHECK(f.recovery.size() == kRecoveryCodeCount);
    CHECK(f.stored.passwordHash.size() == 32 && f.stored.passwordHash.find(kPassword) == std::string::npos);
    RemoteLogin reloaded{[&] { return f.ms; }, [&] { return f.sec; }};
    reloaded.attach(f.storage());
    CHECK(reloaded.configured() && reloaded.username() == kUser);
    return 0;
}

int testLogin() {
    Fixture f;
    CHECK(f.enroll());
    auto ok = f.login.login("a", " dulee ", kPassword, f.code());
    CHECK(ok.result == LoginResult::Ok && ok.token.size() == 64);
    const auto id = f.login.validate(ok.token, "a");
    CHECK(id != 0);
    CHECK(f.login.validate(ok.token, "b") == 0);
    CHECK(f.login.validate(std::string(64, '0'), "a") == 0);
    CHECK(f.login.hasActiveLogin("a") && !f.login.hasActiveLogin("b"));

    // 같은 번호를 다시 쓰면 거절하되 실패로 세지 않는다.
    for (int i = 0; i < kMaxFailures + 1; ++i)
        CHECK(f.login.login("a", kUser, kPassword, f.code()).result == LoginResult::OtpUsed);
    CHECK(f.login.login("a", kUser, kPassword, f.code(1)).result == LoginResult::Ok);
    CHECK(f.login.login("a", kUser, kPassword, f.code(2)).result == LoginResult::Invalid);

    // 유지 시간: 요청이나 화면 전송이 없으면 5분 뒤 끝난다.
    f.ms += kIdleGraceMs - 1;
    CHECK(f.login.validate(ok.token, "a") == id);
    f.ms += kIdleGraceMs - 1;
    f.login.keepAlive(id);
    f.ms += kIdleGraceMs - 1;
    CHECK(f.login.validate(ok.token, "a") == id);
    f.ms += kIdleGraceMs;
    CHECK(f.login.validate(ok.token, "a") == 0);
    f.login.expire();
    CHECK(!f.login.isAlive(id));

    f.sec += 120;
    auto again = f.login.login("a", kUser, kPassword, f.code());
    CHECK(again.result == LoginResult::Ok);
    CHECK(f.login.logout(again.token, "a") != 0);
    CHECK(f.login.validate(again.token, "a") == 0);
    return 0;
}

int testLockout() {
    Fixture f;
    CHECK(f.enroll());
    CHECK(f.login.login("a", "other", kPassword, f.code()).remaining == 4);
    CHECK(f.login.login("a", kUser, "wrong password", f.code()).remaining == 3);
    CHECK(f.login.login("a", kUser, kPassword, f.wrongCode()).remaining == 2);
    CHECK(f.login.login("a", kUser, kPassword, "").remaining == 1);
    auto locked = f.login.login("a", kUser, "wrong password", "");
    CHECK(locked.result == LoginResult::Locked && locked.retryAfterSec == 600);
    // 잠긴 동안에는 맞는 값도 받지 않고, 잠금 시간도 늘어나지 않는다.
    f.ms += 60 * 1000;
    locked = f.login.login("a", kUser, kPassword, f.code());
    CHECK(locked.result == LoginResult::Locked && locked.retryAfterSec == 540);
    CHECK(f.login.lockedForSec("a") == 540 && f.login.lockedForSec("b") == 0);
    // 다른 기기는 잠기지 않는다.
    CHECK(f.login.login("b", kUser, kPassword, f.code()).result == LoginResult::Ok);
    f.ms += 540 * 1000;
    CHECK(f.login.login("a", kUser, "wrong password", "").remaining == 4);
    // 성공하면 횟수가 지워진다.
    f.sec += 60;
    CHECK(f.login.login("a", kUser, kPassword, f.code()).result == LoginResult::Ok);
    CHECK(f.login.login("a", kUser, "wrong password", "").remaining == 4);
    // 마지막 실패 뒤 10분이 지나면 횟수가 지워진다.
    f.ms += kLockoutMs;
    CHECK(f.login.login("a", kUser, "wrong password", "").remaining == 4);

    // 동시에 여러 번 보내도 5회를 넘겨 확인하지 않는다.
    std::atomic<int> invalid{0}, lockedCount{0};
    std::vector<std::thread> threads;
    for (int i = 0; i < 12; ++i) threads.emplace_back([&] {
        const auto r = f.login.login("c", kUser, "wrong password", "").result;
        if (r == LoginResult::Invalid) ++invalid;
        if (r == LoginResult::Locked) ++lockedCount;
    });
    for (auto& t : threads) t.join();
    CHECK(invalid == kMaxFailures - 1 && lockedCount == 12 - (kMaxFailures - 1));
    return 0;
}

int testRecoveryAndRevocation() {
    Fixture f;
    CHECK(f.enroll());
    std::string lower = f.recovery[0];
    for (char& c : lower) if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    f.failSave = true;
    CHECK(f.login.login("a", kUser, kPassword, lower).result == LoginResult::Failed);
    f.failSave = false;
    auto first = f.login.login("a", kUser, kPassword, lower);
    CHECK(first.result == LoginResult::Ok);
    CHECK(f.stored.recoveryHashes.size() == kRecoveryCodeCount - 1);
    CHECK(f.login.login("a", kUser, kPassword, f.recovery[0]).result == LoginResult::Invalid);
    CHECK(f.login.login("a", kUser, kPassword, f.recovery[1]).result == LoginResult::Ok);

    // 계정을 다시 등록하거나 지우면 기존 로그인이 모두 끊긴다.
    CHECK(f.enroll());
    CHECK(f.login.validate(first.token, "a") == 0);
    auto second = f.login.login("a", kUser, kPassword, f.code());
    CHECK(second.result == LoginResult::Ok);
    CHECK(f.login.removeAccount());
    CHECK(!f.hasStored && !f.login.configured() && f.login.validate(second.token, "a") == 0);
    return 0;
}

int testPublicPaths() {
    for (const char* p : {"/api/login", "/api/logout", "/api/device", "/api/control-state", "/api/wake"})
        CHECK(isPublicApiPath(p));
    for (const char* p : {"/api/status", "/api/offer", "/api/login/account", "/api/login/enroll", "/api/clipboard",
                          "/api/files/upload", "/api/files/download", "/api/sessions/x/stats", "/api/update/install"})
        CHECK(!isPublicApiPath(p));
    return 0;
}
} // namespace

int main() {
    if (testVectors() || testEnrollment() || testLogin() || testLockout() || testRecoveryAndRevocation() ||
        testPublicPaths()) return 1;
    std::puts("test_remote_login: PASS");
    return 0;
}
