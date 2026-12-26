#include "anilist_credentials.h"

#include <windows.h>
#include <dpapi.h>

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <variant>
#include <vector>

namespace {

using Bytes = std::vector<uint8_t>;
constexpr size_t kMaxCredentialBytes = 64 * 1024;

void HandleCredentialCall(const flutter::MethodCall<>& call,
                          std::unique_ptr<flutter::MethodResult<>> result) {
  const auto& method = call.method_name();
  if (method != "protect" && method != "unprotect") {
    result->NotImplemented();
    return;
  }

  const auto* bytes = std::get_if<Bytes>(call.arguments());
  if (!bytes || bytes->empty() || bytes->size() > kMaxCredentialBytes) {
    result->Error("unavailable");
    return;
  }

  // DPAPI takes a mutable pointer even for the input-only blob.
  DATA_BLOB input{static_cast<DWORD>(bytes->size()),
                  const_cast<BYTE*>(bytes->data())};
  DATA_BLOB output{};
  const BOOL ok =
      method == "protect"
          ? CryptProtectData(&input, nullptr, nullptr, nullptr, nullptr,
                             CRYPTPROTECT_UI_FORBIDDEN, &output)
          : CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                               CRYPTPROTECT_UI_FORBIDDEN, &output);
  if (!ok || !output.pbData) {
    result->Error("unavailable");
    return;
  }

  auto release = [size = output.cbData](BYTE* data) {
    SecureZeroMemory(data, size);
    LocalFree(data);
  };
  std::unique_ptr<BYTE, decltype(release)> buffer(output.pbData, release);
  // Never return a protected blob that would exceed the unprotect limit.
  if (output.cbData == 0 || output.cbData > kMaxCredentialBytes) {
    result->Error("unavailable");
    return;
  }

  flutter::EncodableValue response;
  auto& payload =
      response.emplace<Bytes>(buffer.get(), buffer.get() + output.cbData);
  result->Success(response);
  SecureZeroMemory(payload.data(), payload.size());
}

}  // namespace

std::unique_ptr<flutter::MethodChannel<>> CreateAniListCredentialsChannel(
    flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<>>(
      messenger, "io.shiori.nouveau.shiori/anilist_credentials",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(HandleCredentialCall);
  return channel;
}
