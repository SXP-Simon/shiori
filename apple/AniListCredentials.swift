import CryptoKit
import Foundation
import Security

#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

enum AniListCredentials {
  private static let queue = DispatchQueue(label: "io.shiori.nouveau.shiori.anilist_credentials")
  private static let keyQuery: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.shiori.nouveau.shiori.anilist_credentials",
    kSecAttrAccount as String: "aes-gcm-v1",
  ]

  private enum StorageError: Error {
    case unavailable
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "io.shiori.nouveau.shiori/anilist_credentials", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let protect = call.method == "protect"
      guard protect || call.method == "unprotect" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let input = call.arguments as? FlutterStandardTypedData, !input.data.isEmpty else {
        result(FlutterError(code: "invalid_input", message: nil, details: nil))
        return
      }
      queue.async {
        let response: Any
        do {
          let key = try loadKey(create: protect)
          let output: Data
          if protect {
            guard let combined = try AES.GCM.seal(input.data, using: key).combined else {
              throw StorageError.unavailable
            }
            output = combined
          } else {
            output = try AES.GCM.open(AES.GCM.SealedBox(combined: input.data), using: key)
          }
          response = FlutterStandardTypedData(bytes: output)
        } catch {
          response = FlutterError(code: "credential_storage", message: nil, details: nil)
        }
        DispatchQueue.main.async { result(response) }
      }
    }
  }

  private static func loadKey(create: Bool) throws -> SymmetricKey {
    var query = keyQuery
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data, data.count == 32 {
      return SymmetricKey(data: data)
    }
    guard create && status == errSecItemNotFound else { throw StorageError.unavailable }

    let key = SymmetricKey(size: .bits256)
    var attributes = keyQuery
    attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    #if os(iOS)
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    #endif
    let added = SecItemAdd(attributes as CFDictionary, nil)
    if added == errSecDuplicateItem {
      return try loadKey(create: false)
    }
    guard added == errSecSuccess else { throw StorageError.unavailable }
    return key
  }
}
