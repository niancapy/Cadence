#include "secret_box_channel.h"

#include <windows.h>
#include <dpapi.h>
#include <wincrypt.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <string>
#include <vector>

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
constexpr DWORD kMaxBytes = 64 * 1024;
constexpr DWORD kBase64 = CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF;

struct DpapiOutput {
  DATA_BLOB blob{};

  ~DpapiOutput() {
    if (blob.pbData) {
      SecureZeroMemory(blob.pbData, blob.cbData);
      LocalFree(blob.pbData);
    }
  }
};

bool Encode(const DATA_BLOB& bytes, std::string& encoded) {
  DWORD size = 0;
  if (!CryptBinaryToStringA(bytes.pbData, bytes.cbData, kBase64, nullptr,
                            &size)) {
    return false;
  }
  encoded.resize(size);
  if (!CryptBinaryToStringA(bytes.pbData, bytes.cbData, kBase64, encoded.data(),
                            &size)) {
    return false;
  }
  encoded.resize(size);
  return true;
}

bool Transform(bool seal, const std::string& value, EncodableValue& output) {
  BYTE context[] = "cadence.secret_box.v1";
  DATA_BLOB entropy{sizeof(context) - 1, context};
  DpapiOutput result;
  if (seal) {
    if (value.size() > kMaxBytes) return false;
    DATA_BLOB input{static_cast<DWORD>(value.size()),
                    reinterpret_cast<BYTE*>(const_cast<char*>(value.data()))};
    if (!CryptProtectData(&input, nullptr, &entropy, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &result.blob)) {
      return false;
    }
    std::string encoded;
    if (!Encode(result.blob, encoded)) return false;
    output = EncodableValue(std::move(encoded));
    return true;
  }

  if (value.empty() || value.size() > MAXDWORD) return false;
  const auto length = static_cast<DWORD>(value.size());
  std::vector<BYTE> decoded(length);
  DATA_BLOB input{length, decoded.data()};
  std::string canonical;
  if (!CryptStringToBinaryA(value.data(), length, CRYPT_STRING_BASE64,
                            input.pbData, &input.cbData, nullptr, nullptr) ||
      !Encode(input, canonical) || canonical != value ||
      !CryptUnprotectData(&input, nullptr, &entropy, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &result.blob)) {
    return false;
  }
  const auto size = result.blob.cbData;
  const auto bytes = reinterpret_cast<const char*>(result.blob.pbData);
  if (size > kMaxBytes ||
      (size && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, bytes,
                                    static_cast<int>(size), nullptr, 0))) {
    return false;
  }
  output = EncodableValue(size ? std::string(bytes, size) : std::string());
  return true;
}
}  // namespace

void RegisterSecretBox(flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<EncodableValue> channel(
      messenger, "cadence/secret_box",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([](const auto& call, auto result) {
    const bool seal = call.method_name() == "seal";
    if (!seal && call.method_name() != "unseal") {
      result->NotImplemented();
      return;
    }
    const auto args = std::get_if<EncodableMap>(call.arguments());
    const std::string* value = nullptr;
    if (args) {
      const auto it = args->find(EncodableValue(seal ? "plaintext" : "ciphertext"));
      if (it != args->end()) value = std::get_if<std::string>(&it->second);
    }
    EncodableValue output;
    if (!value || !Transform(seal, *value, output)) {
      result->Error("secret_storage_failed", "Secret storage failed");
      return;
    }
    result->Success(output);
    auto& text = std::get<std::string>(output);
    SecureZeroMemory(text.data(), text.size());
  });
}
