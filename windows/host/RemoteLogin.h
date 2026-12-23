#pragma once
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

// 원격 접속 로그인: 접속 계정 + 비밀번호 + OTP. 접속받는 기기가 검사한다.
namespace tv::login {

// LAN / VPN 직접 연결은 암호화되지 않은 HTTP라서 비밀번호와 OTP를 보낼 수 없다. 이 빌드에서는 끈다.
inline constexpr bool kDirectNetworkAllowed = false;

inline constexpr const char* kLoginHeader = "X-TailRemote-Login";
inline constexpr int kMaxFailures = 5;
inline constexpr uint64_t kLockoutMs = 10ULL * 60 * 1000;
inline constexpr uint64_t kIdleGraceMs = 5ULL * 60 * 1000;
inline constexpr uint64_t kEnrollmentMs = 10ULL * 60 * 1000;
inline constexpr uint32_t kPasswordIterations = 600000;
inline constexpr size_t kMinPasswordChars = 10;
inline constexpr size_t kRecoveryCodeCount = 10;

struct Account {
    std::string username;
    std::string salt;
    std::string passwordHash;
    uint32_t iterations = kPasswordIterations;
    std::string otpSecret;
    std::vector<std::string> recoveryHashes;
    int64_t lastOtpStep = 0;
};

struct Storage {
    std::function<bool(Account&)> load;
    // nullptr이면 저장된 계정을 지운다.
    std::function<bool(const Account*, std::string*)> save;
};
// settings.json의 "remoteLogin" 항목. OTP 비밀키는 암호화해서 저장한다.
Storage settingsStorage();

enum class LoginResult { Ok, NotConfigured, Invalid, OtpUsed, Locked, Failed };
struct LoginAttempt {
    LoginResult result = LoginResult::Failed;
    std::string token;      // Ok
    int remaining = 0;      // Invalid: 잠기기 전까지 남은 횟수
    int retryAfterSec = 0;  // Locked
};

enum class EnrollError { None, Username, Password, Expired, Otp, Failed };
struct Enrollment {
    EnrollError error = EnrollError::Failed;
    std::string secret; // Base32
    std::string uri;    // otpauth://
};
struct Confirmation {
    EnrollError error = EnrollError::Failed;
    std::vector<std::string> recoveryCodes;
};

class RemoteLogin {
public:
    using Clock = std::function<uint64_t()>;
    using WallClock = std::function<int64_t()>;

    explicit RemoteLogin(Clock monotonicMs = {}, WallClock unixSeconds = {});

    void attach(Storage storage);
    bool configured() const;
    std::string username() const;

    // peer는 접속해 오는 tailnet 기기 하나를 가리키는 값이다.
    LoginAttempt login(const std::string& peer, std::string_view username, std::string_view password,
                       std::string_view otp);
    int lockedForSec(const std::string& peer) const;

    // 유효하면 로그인 번호(0 아님)를 돌려주고 마지막 사용 시각을 갱신한다.
    uint64_t validate(std::string_view token, const std::string& peer);
    bool hasActiveLogin(const std::string& peer) const;
    // 화면 전송이 살아 있는 동안 로그인을 유지한다.
    void keepAlive(uint64_t loginId);
    bool isAlive(uint64_t loginId) const;
    uint64_t logout(std::string_view token, const std::string& peer);
    void expire();

    Enrollment beginEnrollment(std::string_view username, std::string_view password, std::string_view deviceName);
    Confirmation confirmEnrollment(std::string_view otp);
    bool removeAccount(std::string* err = nullptr);

private:
    struct Failures { std::string peer; int count = 0; uint64_t lastMs = 0; uint64_t lockedUntilMs = 0; };
    struct ActiveLogin { uint64_t id = 0; std::string tokenHash; std::string peer; uint64_t lastSeenMs = 0; };

    int lockedForSecLocked(const std::string& peer, uint64_t now) const;
    void pruneLocked(uint64_t now);
    void revokeAllLocked();

    Clock now_;
    WallClock wall_;
    std::mutex attemptMutex_; // 비밀번호 계산을 한 번에 하나로 묶어 동시 시도로 횟수 제한을 피하지 못하게 한다.
    mutable std::mutex mutex_;
    Storage storage_;
    bool hasAccount_ = false;
    Account account_;
    bool hasPending_ = false;
    Account pending_;
    uint64_t pendingSinceMs_ = 0;
    std::vector<Failures> failures_;
    std::vector<ActiveLogin> logins_;
    uint64_t nextId_ = 1;
};

// 로그인하기 전에도 열려 있어야 하는 원격 API인지(기기 찾기, 연결 방향 확인, 깨우기, 로그인).
bool isPublicApiPath(std::string_view path);

std::string base32Encode(std::string_view data);
std::string toHex(std::string_view data);
bool fromHex(std::string_view hex, std::string& out);
std::string otpAt(std::string_view secret, int64_t step);

} // namespace tv::login
