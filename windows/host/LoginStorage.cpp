#include "LoginCrypto.h"
#include "RemoteLogin.h"
#include "SettingsStore.h"

namespace tv::login {
namespace {
constexpr const char* kKey = "remoteLogin";

bool loadAccount(Account& out) {
    auto doc = settings::read();
    auto sub = doc.root()[kKey];
    if (!sub.isObject()) return false;
    Account a;
    std::string sealed;
    a.username = sub.str("username");
    const int64_t iterations = sub.i64("iterations");
    if (a.username.empty() || iterations < 100000 || iterations > 10000000 ||
        !fromHex(sub.str("salt"), a.salt) || !fromHex(sub.str("passwordHash"), a.passwordHash) ||
        a.passwordHash.size() != 32 || !fromHex(sub.str("otpSecret"), sealed) ||
        !crypto::unprotectSecret(sealed, a.otpSecret) || a.otpSecret.size() < 16) {
        return false;
    }
    a.iterations = static_cast<uint32_t>(iterations);
    a.lastOtpStep = sub.i64("lastOtpStep");
    sub["recoveryHashes"].forEachArray([&](JsonVal item) {
        std::string hash;
        if (fromHex(item.str(), hash) && hash.size() == 32) a.recoveryHashes.push_back(std::move(hash));
    });
    out = std::move(a);
    return true;
}

bool saveAccount(const Account* account, std::string* err) {
    if (!account) {
        return settings::update([](MutJsonVal root) { root.erase(kKey); }, err);
    }
    std::string sealed;
    if (!crypto::protectSecret(account->otpSecret, sealed)) {
        if (err) *err = "Could not protect the OTP secret";
        return false;
    }
    return settings::update([&](MutJsonVal root) {
        auto sub = root.addObj(kKey);
        sub.set("username", account->username)
           .set("salt", toHex(account->salt))
           .set("passwordHash", toHex(account->passwordHash))
           .set("iterations", static_cast<int64_t>(account->iterations))
           .set("otpSecret", toHex(sealed))
           .set("lastOtpStep", account->lastOtpStep);
        auto codes = sub.addArr("recoveryHashes");
        for (const auto& hash : account->recoveryHashes) codes.push(toHex(hash));
    }, err);
}
} // namespace

Storage settingsStorage() { return {loadAccount, saveAccount}; }

} // namespace tv::login
