#include "LoginCrypto.h"
#include <windows.h>
#include <bcrypt.h>
#include <wincrypt.h>

namespace tv::login::crypto {
namespace {
struct AlgHandle {
    BCRYPT_ALG_HANDLE h = nullptr;
    AlgHandle(LPCWSTR id, ULONG flags) {
        if (!BCRYPT_SUCCESS(BCryptOpenAlgorithmProvider(&h, id, nullptr, flags))) h = nullptr;
    }
    ~AlgHandle() { if (h) BCryptCloseAlgorithmProvider(h, 0); }
    AlgHandle(const AlgHandle&) = delete;
    AlgHandle& operator=(const AlgHandle&) = delete;
};
PUCHAR bytes(std::string_view s) {
    return reinterpret_cast<PUCHAR>(const_cast<char*>(s.data()));
}
bool digest(LPCWSTR alg, ULONG flags, std::string_view key, std::string_view data, size_t length, std::string& out) {
    AlgHandle provider(alg, flags);
    if (!provider.h) return false;
    std::string result(length, '\0');
    if (!BCRYPT_SUCCESS(BCryptHash(provider.h, key.empty() ? nullptr : bytes(key), static_cast<ULONG>(key.size()),
                                   bytes(data), static_cast<ULONG>(data.size()),
                                   bytes(result), static_cast<ULONG>(result.size())))) {
        return false;
    }
    out = std::move(result);
    return true;
}
bool transform(bool seal, std::string_view in, std::string& out) {
    DATA_BLOB source{static_cast<DWORD>(in.size()), bytes(in)};
    DATA_BLOB result{};
    const DWORD flags = CRYPTPROTECT_UI_FORBIDDEN | (seal ? CRYPTPROTECT_LOCAL_MACHINE : 0u);
    const BOOL ok = seal
        ? CryptProtectData(&source, L"TailRemote OTP", nullptr, nullptr, nullptr, flags, &result)
        : CryptUnprotectData(&source, nullptr, nullptr, nullptr, nullptr, flags, &result);
    if (!ok || !result.pbData) return false;
    out.assign(reinterpret_cast<const char*>(result.pbData), result.cbData);
    SecureZeroMemory(result.pbData, result.cbData);
    LocalFree(result.pbData);
    return true;
}
} // namespace

bool randomBytes(size_t count, std::string& out) {
    std::string result(count, '\0');
    if (!BCRYPT_SUCCESS(BCryptGenRandom(nullptr, bytes(result), static_cast<ULONG>(count),
                                        BCRYPT_USE_SYSTEM_PREFERRED_RNG))) {
        return false;
    }
    out = std::move(result);
    return true;
}

bool pbkdf2Sha256(std::string_view password, std::string_view salt, uint32_t iterations, std::string& out) {
    AlgHandle provider(BCRYPT_SHA256_ALGORITHM, BCRYPT_ALG_HANDLE_HMAC_FLAG);
    if (!provider.h) return false;
    std::string result(32, '\0');
    if (!BCRYPT_SUCCESS(BCryptDeriveKeyPBKDF2(provider.h, bytes(password), static_cast<ULONG>(password.size()),
                                              bytes(salt), static_cast<ULONG>(salt.size()), iterations,
                                              bytes(result), static_cast<ULONG>(result.size()), 0))) {
        return false;
    }
    out = std::move(result);
    return true;
}

bool sha256(std::string_view data, std::string& out) {
    return digest(BCRYPT_SHA256_ALGORITHM, 0, {}, data, 32, out);
}

bool hmacSha1(std::string_view key, std::string_view message, std::string& out) {
    return !key.empty() && digest(BCRYPT_SHA1_ALGORITHM, BCRYPT_ALG_HANDLE_HMAC_FLAG, key, message, 20, out);
}

bool protectSecret(std::string_view plain, std::string& out) { return transform(true, plain, out); }
bool unprotectSecret(std::string_view sealed, std::string& out) { return transform(false, sealed, out); }

} // namespace tv::login::crypto
