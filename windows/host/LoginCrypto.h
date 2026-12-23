#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

// 원격 로그인에 쓰는 운영체제 암호 기능. 로그인 규칙(RemoteLogin)과 분리해 둔다.
namespace tv::login::crypto {

bool randomBytes(size_t count, std::string& out);
bool pbkdf2Sha256(std::string_view password, std::string_view salt, uint32_t iterations, std::string& out);
bool sha256(std::string_view data, std::string& out);
bool hmacSha1(std::string_view key, std::string_view message, std::string& out);

// 이 PC에서만 풀 수 있게 암호화한다(DPAPI, 서비스와 패널이 함께 쓰므로 PC 단위).
bool protectSecret(std::string_view plain, std::string& out);
bool unprotectSecret(std::string_view sealed, std::string& out);

} // namespace tv::login::crypto
