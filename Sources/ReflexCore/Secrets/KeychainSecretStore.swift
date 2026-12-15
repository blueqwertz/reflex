#if canImport(Security)
import Foundation
import Security

/// Generic-password items, service `at.reflex.api-keys`, account = `SecretKey.rawValue`.
public struct KeychainSecretStore: SecretStore {
  public let service: String

  public init(service: String = "at.reflex.api-keys") {
    self.service = service
  }

  private func baseQuery(_ key: SecretKey) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: key.rawValue,
    ]
  }

  public func secret(_ key: SecretKey) -> String? {
    var query = baseQuery(key)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty
    else { return nil }
    return value
  }

  public func setSecret(_ value: String, for key: SecretKey) throws {
    let data = Data(value.utf8)
    let update: [String: Any] = [kSecValueData as String: data]
    var status = SecItemUpdate(baseQuery(key) as CFDictionary, update as CFDictionary)
    if status == errSecItemNotFound {
      var add = baseQuery(key)
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      add[kSecAttrLabel as String] = "Reflex – \(key.displayName)"
      status = SecItemAdd(add as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw SecretStoreError("Keychain write failed (OSStatus \(status))")
    }
  }

  public func deleteSecret(_ key: SecretKey) throws {
    let status = SecItemDelete(baseQuery(key) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw SecretStoreError("Keychain delete failed (OSStatus \(status))")
    }
  }
}
#endif
