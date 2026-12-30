import CryptoKit
import FlutterMacOS
import Foundation
import Security

enum SecretBoxChannel {
  private enum Failure: Error { case invalid }
  private static let maxBytes = 64 * 1024

  private static func key(create: Bool) throws -> SymmetricKey {
    var attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "cadence.secret_box.v1",
      kSecAttrAccount as String: "cadence_plugin_secret_box_v1",
    ]
    var query = attributes
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess {
      guard let data = item as? Data, data.count == 32 else { throw Failure.invalid }
      return SymmetricKey(data: data)
    }
    guard status == errSecItemNotFound, create else { throw Failure.invalid }
    let key = SymmetricKey(size: .bits256)
    attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
      throw Failure.invalid
    }
    return key
  }

  static func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let args = call.arguments as? [String: Any]
    do {
      switch call.method {
      case "seal":
        guard let text = args?["plaintext"] as? String, text.utf8.count <= maxBytes else {
          throw Failure.invalid
        }
        let box = try AES.GCM.seal(Data(text.utf8), using: key(create: true))
        guard let combined = box.combined else { throw Failure.invalid }
        result(combined.base64EncodedString())
      case "unseal":
        guard let text = args?["ciphertext"] as? String,
              let combined = Data(base64Encoded: text),
              combined.count <= maxBytes + 28, combined.base64EncodedString() == text else {
          throw Failure.invalid
        }
        let box = try AES.GCM.SealedBox(combined: combined)
        let bytes = try AES.GCM.open(box, using: key(create: false))
        guard let plaintext = String(data: bytes, encoding: .utf8) else { throw Failure.invalid }
        result(plaintext)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: "secret_storage_failed", message: "Secret storage failed", details: nil))
    }
  }
}
