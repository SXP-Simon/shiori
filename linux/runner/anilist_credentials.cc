#include "anilist_credentials.h"

#include <libsecret/secret.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/rand.h>

#include <array>
#include <cstring>
#include <memory>
#include <vector>

namespace {

constexpr size_t kKeySize = 32;
constexpr size_t kNonceSize = 12;
constexpr size_t kTagSize = 16;
constexpr size_t kHeaderSize = 1 + kNonceSize + kTagSize;
constexpr size_t kMaxCredentialSize = 64 * 1024;
constexpr uint8_t kFormatVersion = 1;

const SecretSchema kKeySchema = {
    "io.shiori.nouveau.shiori.AniListCredentials",
    SECRET_SCHEMA_NONE,
    {{"purpose", SECRET_SCHEMA_ATTRIBUTE_STRING}, {nullptr, {}}},
};

struct Key {
  std::array<uint8_t, kKeySize> data;
  ~Key() { OPENSSL_cleanse(data.data(), data.size()); }
};

// Serialize key creation when multiple credential calls reach the worker pool.
GMutex key_mutex;

bool load_key(Key& key, bool create) {
  g_autoptr(GMutexLocker) lock = g_mutex_locker_new(&key_mutex);
  g_autoptr(GError) error = nullptr;
  std::unique_ptr<gchar, decltype(&secret_password_free)> stored(
      secret_password_lookup_sync(&kKeySchema, nullptr, &error, "purpose",
                                  "account-key", nullptr),
      secret_password_free);
  if (error) return false;
  if (stored) {
    gsize length = 0;
    g_autofree guchar* decoded = g_base64_decode(stored.get(), &length);
    if (length == key.data.size()) {
      std::memcpy(key.data.data(), decoded, length);
    }
    OPENSSL_cleanse(decoded, length);
    return length == key.data.size();
  }
  if (!create || RAND_bytes(key.data.data(), key.data.size()) != 1) return false;
  std::unique_ptr<gchar, decltype(&secret_password_free)> encoded(
      g_base64_encode(key.data.data(), key.data.size()), secret_password_free);
  return secret_password_store_sync(&kKeySchema, SECRET_COLLECTION_DEFAULT,
                                    "Shiori AniList encryption key", encoded.get(),
                                    nullptr, nullptr, "purpose", "account-key",
                                    nullptr);
}

bool seal(const Key& key, GBytes* input, std::vector<uint8_t>& output) {
  gsize length = 0;
  auto* bytes = static_cast<const uint8_t*>(g_bytes_get_data(input, &length));
  output.resize(kHeaderSize + length);
  output[0] = kFormatVersion;
  auto* nonce = output.data() + 1;
  auto* tag = nonce + kNonceSize;
  auto* ciphertext = tag + kTagSize;
  std::unique_ptr<EVP_CIPHER_CTX, decltype(&EVP_CIPHER_CTX_free)> ctx(
      EVP_CIPHER_CTX_new(), EVP_CIPHER_CTX_free);
  int written = 0;
  int tail = 0;
  return ctx && RAND_bytes(nonce, kNonceSize) == 1 &&
         EVP_EncryptInit_ex(ctx.get(), EVP_aes_256_gcm(), nullptr,
                            key.data.data(), nonce) == 1 &&
         EVP_EncryptUpdate(ctx.get(), ciphertext, &written, bytes, length) == 1 &&
         EVP_EncryptFinal_ex(ctx.get(), ciphertext + written, &tail) == 1 &&
         static_cast<size_t>(written + tail) == length &&
         EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_GET_TAG, kTagSize, tag) == 1;
}

bool unseal(const Key& key, GBytes* input, std::vector<uint8_t>& output) {
  gsize length = 0;
  auto* bytes = static_cast<const uint8_t*>(g_bytes_get_data(input, &length));
  if (length <= kHeaderSize || bytes[0] != kFormatVersion) return false;
  auto* nonce = bytes + 1;
  auto* tag = nonce + kNonceSize;
  auto* ciphertext = tag + kTagSize;
  output.resize(length - kHeaderSize);
  std::unique_ptr<EVP_CIPHER_CTX, decltype(&EVP_CIPHER_CTX_free)> ctx(
      EVP_CIPHER_CTX_new(), EVP_CIPHER_CTX_free);
  int written = 0;
  int tail = 0;
  return ctx &&
         EVP_DecryptInit_ex(ctx.get(), EVP_aes_256_gcm(), nullptr,
                            key.data.data(), nonce) == 1 &&
         EVP_DecryptUpdate(ctx.get(), output.data(), &written, ciphertext,
                           output.size()) == 1 &&
         EVP_CIPHER_CTX_ctrl(ctx.get(), EVP_CTRL_GCM_SET_TAG, kTagSize,
                             const_cast<uint8_t*>(tag)) == 1 &&
         EVP_DecryptFinal_ex(ctx.get(), output.data() + written, &tail) == 1 &&
         static_cast<size_t>(written + tail) == output.size();
}

struct Request {
  bool protect;
  GBytes* input;
  ~Request() { g_bytes_unref(input); }
};

void process_credential(GTask* task, gpointer, gpointer data, GCancellable*) {
  const auto& request = *static_cast<Request*>(data);
  std::vector<uint8_t> output;
  Key key;
  const bool succeeded = load_key(key, request.protect) &&
                         (request.protect ? seal(key, request.input, output)
                                          : unseal(key, request.input, output));
  if (succeeded) {
    g_task_return_pointer(task, g_bytes_new(output.data(), output.size()),
                          reinterpret_cast<GDestroyNotify>(g_bytes_unref));
  } else {
    g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED,
                            "Secure credential storage is unavailable");
  }
  if (!request.protect && !output.empty()) {
    OPENSSL_cleanse(output.data(), output.size());
  }
}

void complete_credential(GObject* source, GAsyncResult* result, gpointer) {
  auto* call = FL_METHOD_CALL(source);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GBytes) output =
      static_cast<GBytes*>(g_task_propagate_pointer(G_TASK(result), &error));
  if (!output) {
    fl_method_call_respond_error(call, "credential_storage", error->message,
                                 nullptr, nullptr);
    return;
  }
  gsize length = 0;
  auto* bytes = static_cast<const uint8_t*>(g_bytes_get_data(output, &length));
  g_autoptr(FlValue) value = fl_value_new_uint8_list(bytes, length);
  fl_method_call_respond_success(call, value, nullptr);
}

void handle_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  const bool protect = g_str_equal(method, "protect");
  if (!protect && !g_str_equal(method, "unprotect")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  FlValue* args = fl_method_call_get_args(call);
  if (fl_value_get_type(args) != FL_VALUE_TYPE_UINT8_LIST ||
      fl_value_get_length(args) == 0 ||
      fl_value_get_length(args) > kMaxCredentialSize + (protect ? 0 : kHeaderSize)) {
    fl_method_call_respond_error(call, "invalid_arguments", "Invalid credential",
                                 nullptr, nullptr);
    return;
  }

  // A locked collection can prompt the user. Keep Secret Service work off GTK.
  g_autoptr(GTask) task = g_task_new(call, nullptr, complete_credential, nullptr);
  auto* request = new Request{
      protect,
      g_bytes_new(fl_value_get_uint8_list(args), fl_value_get_length(args)),
  };
  g_task_set_task_data(task, request, [](gpointer data) {
    delete static_cast<Request*>(data);
  });
  g_task_run_in_thread(task, process_credential);
}

}  // namespace

FlMethodChannel* create_anilist_credentials_channel(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "io.shiori.nouveau.shiori/anilist_credentials",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle_call, nullptr, nullptr);
  return channel;
}
