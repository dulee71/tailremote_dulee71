#include "RemoteLogin.h"
#include "LoginCrypto.h"
#include <algorithm>
#include <chrono>
#include <cstddef>

namespace tv::login {
namespace {
constexpr int64_t kOtpPeriodSec = 30;
constexpr size_t kMaxPeers = 256;
constexpr size_t kMaxLogins = 64;

bool sameBytes(std::string_view a, std::string_view b) {
    if (a.empty() || a.size() != b.size()) return false;
    unsigned char diff = 0;
    for (size_t i = 0; i < a.size(); ++i)
        diff |= static_cast<unsigned char>(a[i]) ^ static_cast<unsigned char>(b[i]);
    return diff == 0;
}
void wipe(std::string& s) {
    volatile char* p = s.data();
    for (size_t i = 0; i < s.size(); ++i) p[i] = 0;
    s.clear();
}
std::string_view trim(std::string_view s) {
    const auto first = s.find_first_not_of(" \t\r\n");
    if (first == std::string_view::npos) return {};
    return s.substr(first, s.find_last_not_of(" \t\r\n") - first + 1);
}
size_t characterCount(std::string_view utf8) {
    size_t n = 0;
    for (unsigned char c : utf8) n += (c & 0xC0u) != 0x80u;
    return n;
}
bool validUsername(std::string_view name) {
    if (name.empty() || name.size() > 48) return false;
    for (unsigned char c : name) if (c < 0x20 || c == 0x7F) return false;
    return true;
}
// 숫자 6자리(OTP) 또는 복구 코드 16자를 같은 모양으로 맞춘다.
std::string normalizeCode(std::string_view raw) {
    std::string out;
    for (char c : raw) {
        if (c == ' ' || c == '-' || c == '\t') continue;
        if (c >= 'a' && c <= 'z') c = static_cast<char>(c - 'a' + 'A');
        out.push_back(c);
        if (out.size() > 32) break;
    }
    return out;
}
bool isOtp(std::string_view code) {
    return code.size() == 6 && std::all_of(code.begin(), code.end(), [](char c) { return c >= '0' && c <= '9'; });
}
std::string percentEncode(std::string_view s) {
    static constexpr char kHex[] = "0123456789ABCDEF";
    std::string out;
    for (unsigned char c : s) {
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '_' || c == '.' || c == '~') {
            out.push_back(static_cast<char>(c));
        } else {
            out.push_back('%');
            out.push_back(kHex[c >> 4]);
            out.push_back(kHex[c & 15]);
        }
    }
    return out;
}
// 맞는 단계 번호를 돌려준다. 없으면 0.
int64_t matchOtp(std::string_view secret, std::string_view code, int64_t nowSec) {
    const int64_t current = nowSec / kOtpPeriodSec;
    int64_t matched = 0;
    for (int64_t step = current - 1; step <= current + 1; ++step) {
        if (sameBytes(otpAt(secret, step), code)) matched = step;
    }
    return matched;
}
} // namespace

std::string toHex(std::string_view data) {
    static constexpr char kHex[] = "0123456789abcdef";
    std::string out;
    out.reserve(data.size() * 2);
    for (unsigned char c : data) { out.push_back(kHex[c >> 4]); out.push_back(kHex[c & 15]); }
    return out;
}

bool fromHex(std::string_view hex, std::string& out) {
    if (hex.empty() || hex.size() % 2 != 0) return false;
    auto nibble = [](char c) -> int {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
    };
    std::string result;
    result.reserve(hex.size() / 2);
    for (size_t i = 0; i < hex.size(); i += 2) {
        const int hi = nibble(hex[i]), lo = nibble(hex[i + 1]);
        if (hi < 0 || lo < 0) return false;
        result.push_back(static_cast<char>((hi << 4) | lo));
    }
    out = std::move(result);
    return true;
}

std::string base32Encode(std::string_view data) {
    static constexpr char kAlphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    std::string out;
    uint32_t buffer = 0;
    int bits = 0;
    for (unsigned char c : data) {
        buffer = (buffer << 8) | c;
        bits += 8;
        while (bits >= 5) {
            bits -= 5;
            out.push_back(kAlphabet[(buffer >> bits) & 31u]);
        }
    }
    if (bits > 0) out.push_back(kAlphabet[(buffer << (5 - bits)) & 31u]);
    return out;
}

std::string otpAt(std::string_view secret, int64_t step) {
    std::string message(8, '\0');
    auto value = static_cast<uint64_t>(step);
    for (int i = 7; i >= 0; --i) { message[i] = static_cast<char>(value & 0xFFu); value >>= 8; }
    std::string mac;
    if (!crypto::hmacSha1(secret, message, mac) || mac.size() != 20) return {};
    const size_t offset = static_cast<unsigned char>(mac[19]) & 15u;
    uint32_t number = 0;
    for (size_t i = 0; i < 4; ++i) number = (number << 8) | static_cast<unsigned char>(mac[offset + i]);
    number = (number & 0x7FFFFFFFu) % 1000000u;
    std::string code(6, '0');
    for (int i = 5; i >= 0; --i) { code[i] = static_cast<char>('0' + number % 10); number /= 10; }
    return code;
}

bool isPublicApiPath(std::string_view path) {
    return path == "/api/login" || path == "/api/logout" || path == "/api/device" ||
           path == "/api/control-state" || path == "/api/wake";
}

RemoteLogin::RemoteLogin(Clock monotonicMs, WallClock unixSeconds)
    : now_(std::move(monotonicMs)), wall_(std::move(unixSeconds)) {
    if (!now_) now_ = [] {
        return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count());
    };
    if (!wall_) wall_ = [] {
        return static_cast<int64_t>(std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count());
    };
}

void RemoteLogin::attach(Storage storage) {
    std::lock_guard lock(mutex_);
    storage_ = std::move(storage);
    Account loaded;
    hasAccount_ = storage_.load && storage_.load(loaded);
    account_ = hasAccount_ ? std::move(loaded) : Account{};
}

bool RemoteLogin::configured() const {
    std::lock_guard lock(mutex_);
    return hasAccount_;
}

std::string RemoteLogin::username() const {
    std::lock_guard lock(mutex_);
    return hasAccount_ ? account_.username : std::string{};
}

int RemoteLogin::lockedForSecLocked(const std::string& peer, uint64_t now) const {
    for (const auto& f : failures_) {
        if (f.peer == peer && f.lockedUntilMs > now) return static_cast<int>((f.lockedUntilMs - now + 999) / 1000);
    }
    return 0;
}

int RemoteLogin::lockedForSec(const std::string& peer) const {
    const auto now = now_();
    std::lock_guard lock(mutex_);
    return lockedForSecLocked(peer, now);
}

void RemoteLogin::pruneLocked(uint64_t now) {
    std::erase_if(failures_, [&](const Failures& f) {
        return f.lockedUntilMs ? f.lockedUntilMs <= now : now - f.lastMs >= kLockoutMs;
    });
    std::erase_if(logins_, [&](const ActiveLogin& l) { return now - l.lastSeenMs >= kIdleGraceMs; });
}

void RemoteLogin::expire() {
    const auto now = now_();
    std::lock_guard lock(mutex_);
    pruneLocked(now);
    if (hasPending_ && now - pendingSinceMs_ >= kEnrollmentMs) {
        hasPending_ = false;
        wipe(pending_.otpSecret);
        pending_ = Account{};
    }
}

LoginAttempt RemoteLogin::login(const std::string& peer, std::string_view username, std::string_view password,
                                std::string_view otp) {
    std::lock_guard attempt(attemptMutex_);
    LoginAttempt out;
    Account account;
    {
        const auto now = now_();
        std::lock_guard lock(mutex_);
        if (!hasAccount_) { out.result = LoginResult::NotConfigured; return out; }
        pruneLocked(now);
        out.retryAfterSec = lockedForSecLocked(peer, now);
        if (out.retryAfterSec > 0) { out.result = LoginResult::Locked; return out; }
        account = account_;
    }

    // 아이디가 틀려도 같은 계산을 해서 걸리는 시간으로 아이디를 알아내지 못하게 한다.
    std::string derived;
    if (password.size() > 1024 || !crypto::pbkdf2Sha256(password, account.salt, account.iterations, derived)) {
        if (password.size() <= 1024) return out;
        derived.clear();
    }
    const bool userOk = sameBytes(trim(username), account.username);
    const bool passwordOk = sameBytes(derived, account.passwordHash);
    wipe(derived);

    const std::string code = normalizeCode(otp);
    int64_t otpStep = 0;
    size_t recoveryIndex = account.recoveryHashes.size();
    if (isOtp(code)) {
        otpStep = matchOtp(account.otpSecret, code, wall_());
    } else if (code.size() == 16) {
        std::string hashed;
        if (crypto::sha256(code, hashed)) {
            for (size_t i = 0; i < account.recoveryHashes.size(); ++i)
                if (sameBytes(hashed, account.recoveryHashes[i])) recoveryIndex = i;
        }
    }
    const bool usedRecovery = recoveryIndex < account.recoveryHashes.size();
    // 한 번 쓴 OTP는 다시 받지 않는다. 다른 값이 모두 맞을 때만 알려 주고 실패로 세지 않는다.
    if (userOk && passwordOk && otpStep != 0 && otpStep <= account.lastOtpStep) {
        out.result = LoginResult::OtpUsed;
        return out;
    }
    const bool ok = userOk && passwordOk && (otpStep != 0 || usedRecovery);

    std::string token, tokenHash;
    if (ok) {
        std::string raw;
        if (!crypto::randomBytes(32, raw)) return out;
        token = toHex(raw);
        if (!crypto::sha256(token, tokenHash)) return out;
    }

    const auto now = now_();
    std::lock_guard lock(mutex_);
    // 계산하는 사이에 계정이 바뀌었으면 옛 값으로 통과시키지 않는다.
    if (!hasAccount_ || account_.salt != account.salt) { out.result = LoginResult::NotConfigured; return out; }
    if (!ok) {
        auto it = std::find_if(failures_.begin(), failures_.end(), [&](const Failures& f) { return f.peer == peer; });
        if (it == failures_.end()) {
            if (failures_.size() >= kMaxPeers) {
                failures_.erase(std::min_element(failures_.begin(), failures_.end(),
                    [](const Failures& a, const Failures& b) { return a.lastMs < b.lastMs; }));
            }
            failures_.push_back({peer});
            it = failures_.end() - 1;
        }
        it->lastMs = now;
        if (++it->count >= kMaxFailures) {
            it->lockedUntilMs = now + kLockoutMs;
            out.result = LoginResult::Locked;
            out.retryAfterSec = static_cast<int>(kLockoutMs / 1000);
        } else {
            out.result = LoginResult::Invalid;
            out.remaining = kMaxFailures - it->count;
        }
        return out;
    }

    Account next = account_;
    if (otpStep != 0) next.lastOtpStep = otpStep;
    else next.recoveryHashes.erase(next.recoveryHashes.begin() + static_cast<std::ptrdiff_t>(recoveryIndex));
    const bool saved = !storage_.save || storage_.save(&next, nullptr);
    // 복구 코드는 지운 사실을 저장하지 못하면 다시 쓰일 수 있으므로 받지 않는다.
    if (!saved && otpStep == 0) return out;
    account_ = std::move(next);

    std::erase_if(failures_, [&](const Failures& f) { return f.peer == peer; });
    if (logins_.size() >= kMaxLogins) {
        logins_.erase(std::min_element(logins_.begin(), logins_.end(),
            [](const ActiveLogin& a, const ActiveLogin& b) { return a.lastSeenMs < b.lastSeenMs; }));
    }
    logins_.push_back({nextId_++, std::move(tokenHash), peer, now});
    out.result = LoginResult::Ok;
    out.token = std::move(token);
    return out;
}

uint64_t RemoteLogin::validate(std::string_view token, const std::string& peer) {
    std::string hashed;
    if (token.size() != 64 || !crypto::sha256(token, hashed)) return 0;
    const auto now = now_();
    std::lock_guard lock(mutex_);
    if (!hasAccount_) return 0;
    for (auto& l : logins_) {
        if (l.peer == peer && now - l.lastSeenMs < kIdleGraceMs && sameBytes(l.tokenHash, hashed)) {
            l.lastSeenMs = now;
            return l.id;
        }
    }
    return 0;
}

bool RemoteLogin::hasActiveLogin(const std::string& peer) const {
    const auto now = now_();
    std::lock_guard lock(mutex_);
    return hasAccount_ && std::any_of(logins_.begin(), logins_.end(), [&](const ActiveLogin& l) {
        return l.peer == peer && now - l.lastSeenMs < kIdleGraceMs;
    });
}

void RemoteLogin::keepAlive(uint64_t loginId) {
    const auto now = now_();
    std::lock_guard lock(mutex_);
    for (auto& l : logins_) if (l.id == loginId) l.lastSeenMs = now;
}

bool RemoteLogin::isAlive(uint64_t loginId) const {
    std::lock_guard lock(mutex_);
    return std::any_of(logins_.begin(), logins_.end(), [&](const ActiveLogin& l) { return l.id == loginId; });
}

uint64_t RemoteLogin::logout(std::string_view token, const std::string& peer) {
    const auto id = validate(token, peer);
    if (id == 0) return 0;
    std::lock_guard lock(mutex_);
    std::erase_if(logins_, [&](const ActiveLogin& l) { return l.id == id; });
    return id;
}

void RemoteLogin::revokeAllLocked() {
    logins_.clear();
    failures_.clear();
}

Enrollment RemoteLogin::beginEnrollment(std::string_view username, std::string_view password,
                                        std::string_view deviceName) {
    Enrollment out;
    const auto name = trim(username);
    if (!validUsername(name)) { out.error = EnrollError::Username; return out; }
    if (characterCount(password) < kMinPasswordChars || password.size() > 1024) {
        out.error = EnrollError::Password;
        return out;
    }
    Account next;
    next.username = std::string(name);
    if (!crypto::randomBytes(16, next.salt) || !crypto::randomBytes(20, next.otpSecret) ||
        !crypto::pbkdf2Sha256(password, next.salt, next.iterations, next.passwordHash)) {
        return out;
    }
    // QR 코드가 너무 촘촘해지지 않게 기기 이름은 짧게 자른다.
    std::string device(deviceName.substr(0, 32));
    while (!device.empty() && device.size() < deviceName.size() &&
           (static_cast<unsigned char>(deviceName[device.size()]) & 0xC0u) == 0x80u) device.pop_back();
    out.secret = base32Encode(next.otpSecret);
    const std::string label = "otpauth://totp/TailRemote:" + percentEncode(next.username);
    const std::string query = "?secret=" + out.secret + "&issuer=TailRemote";
    const std::string suffix = device.empty() ? std::string{} : "%40" + percentEncode(device);
    // QR에는 271바이트까지만 들어간다. 넘으면 기기 이름을 뺀다.
    out.uri = label + (label.size() + suffix.size() + query.size() <= 270 ? suffix : std::string{}) + query;
    const auto now = now_();
    std::lock_guard lock(mutex_);
    pending_ = std::move(next);
    pendingSinceMs_ = now;
    hasPending_ = true;
    out.error = EnrollError::None;
    return out;
}

Confirmation RemoteLogin::confirmEnrollment(std::string_view otp) {
    Confirmation out;
    std::vector<std::string> codes, hashes;
    for (size_t i = 0; i < kRecoveryCodeCount; ++i) {
        std::string raw, hashed;
        if (!crypto::randomBytes(10, raw)) return out;
        const std::string code = base32Encode(raw);
        if (!crypto::sha256(code, hashed)) return out;
        hashes.push_back(std::move(hashed));
        codes.push_back(code.substr(0, 4) + "-" + code.substr(4, 4) + "-" + code.substr(8, 4) + "-" + code.substr(12, 4));
    }
    const std::string code = normalizeCode(otp);
    const auto now = now_();
    std::lock_guard lock(mutex_);
    if (!hasPending_ || now - pendingSinceMs_ >= kEnrollmentMs) {
        hasPending_ = false;
        pending_ = Account{};
        out.error = EnrollError::Expired;
        return out;
    }
    const auto step = isOtp(code) ? matchOtp(pending_.otpSecret, code, wall_()) : 0;
    if (step == 0) { out.error = EnrollError::Otp; return out; }
    Account next = pending_;
    // 등록할 때 쓴 번호로 바로 한 번 로그인할 수 있게 한 단계 앞까지만 막는다.
    next.lastOtpStep = step - 1;
    next.recoveryHashes = std::move(hashes);
    if (storage_.save && !storage_.save(&next, nullptr)) return out;
    account_ = std::move(next);
    hasAccount_ = true;
    hasPending_ = false;
    pending_ = Account{};
    revokeAllLocked();
    out.recoveryCodes = std::move(codes);
    out.error = EnrollError::None;
    return out;
}

bool RemoteLogin::removeAccount(std::string* err) {
    std::lock_guard lock(mutex_);
    if (storage_.save && !storage_.save(nullptr, err)) return false;
    hasAccount_ = false;
    account_ = Account{};
    hasPending_ = false;
    pending_ = Account{};
    revokeAllLocked();
    return true;
}

} // namespace tv::login
