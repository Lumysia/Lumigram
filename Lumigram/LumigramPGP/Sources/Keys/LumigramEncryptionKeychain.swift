import Foundation
import Security

/// Own secret keys in the Keychain: one generic-password item per key, its account attribute
/// "<account>:<fingerprint>" so keys never collide. Readable after the first unlock, so messages open without
/// prompts; a key that doesn't sync stays on this device only, out of device backups too.
///
/// Items live in the app group's access group, which the notification service can read too, so notifications can show
/// decrypted text.
public struct LumigramKeychainBackend: LumigramKeyBackend {
    private static let service = "lumigram.encryption.secret-key"
    private let accessGroup: String?

    /// `accessGroup`: the app group ("group.<bundle id>"); nil only in tests.
    public init(accessGroup: String?) {
        self.accessGroup = accessGroup
    }

    private func name(_ key: LumigramStoredKey, account: Int64) -> String {
        return "\(account):\(key.fingerprint)"
    }

    /// Exactly this item: the sync attribute and the access group are part of what identifies one.
    private func query(_ key: LumigramStoredKey, account: Int64, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: self.name(key, account: account),
            kSecAttrSynchronizable as String: NSNumber(value: key.synchronizable),
        ]
        if let group {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }

    /// The item's generic attribute: when the key was added, and "unvouched" after a space for a key made because
    /// the one before may have leaked.
    static func encode(_ added: Double, unvouched: Bool) -> Data {
        return Data((String(added) + (unvouched ? " unvouched" : "")).utf8)
    }

    static func decode(_ data: Data?) -> (added: Double, unvouched: Bool) {
        let parts = (data.flatMap { String(data: $0, encoding: .utf8) } ?? "").split(separator: " ")
        return (parts.first.flatMap { Double(String($0)) } ?? 0.0, parts.dropFirst().contains("unvouched"))
    }

    public func keys(account: Int64) -> [LumigramStoredKey]? {
        return self.keys(prefix: "\(account):")
    }

    /// The secret keys of every account, for a backup opened before its accounts are signed in here.
    public func allSecretKeys() -> [String] {
        return self.keys(prefix: "")?.map(\.secretKey) ?? []
    }

    private func keys(prefix: String) -> [LumigramStoredKey]? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        if let group = self.accessGroup {
            query[kSecAttrAccessGroup as String] = group
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            return nil
        }
        return items.compactMap { item -> LumigramStoredKey? in
            guard let name = item[kSecAttrAccount as String] as? String, name.hasPrefix(prefix), let data = item[kSecValueData as String] as? Data, let secretKey = String(data: data, encoding: .utf8) else {
                return nil
            }
            let fingerprint = String(name.dropFirst(prefix.count))
            let synchronizable = (item[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue ?? false
            let generic = Self.decode(item[kSecAttrGeneric as String] as? Data)
            return LumigramStoredKey(fingerprint: fingerprint, secretKey: secretKey, synchronizable: synchronizable, added: generic.added, unvouched: generic.unvouched)
        }
    }

    public func add(_ key: LumigramStoredKey, account: Int64) -> Bool {
        var item = self.query(key, account: account, group: self.accessGroup)
        item[kSecAttrAccessible as String] = key.synchronizable ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrGeneric as String] = Self.encode(key.added, unvouched: key.unvouched)
        item[kSecValueData as String] = Data(key.secretKey.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    public func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool {
        let update: [String: Any] = [kSecAttrGeneric as String: Self.encode(added, unvouched: key.unvouched)]
        return SecItemUpdate(self.query(key, account: account, group: self.accessGroup) as CFDictionary, update as CFDictionary) == errSecSuccess
    }

    public func replace(_ key: LumigramStoredKey, secretKey: String, account: Int64) -> Bool {
        let update: [String: Any] = [kSecValueData as String: Data(secretKey.utf8)]
        return SecItemUpdate(self.query(key, account: account, group: self.accessGroup) as CFDictionary, update as CFDictionary) == errSecSuccess
    }

    public func delete(_ key: LumigramStoredKey, account: Int64) -> Bool {
        return SecItemDelete(self.query(key, account: account, group: self.accessGroup) as CFDictionary) == errSecSuccess
    }

    /// Reset Encryption: every own key of every account, synced copies too (deleting one deletes it on the user's
    /// other devices). Whether nothing is left.
    public func removeEverything() -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
        if let group = self.accessGroup {
            query[kSecAttrAccessGroup as String] = group
        }
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// A random 256-bit key kept in the Keychain on this device only (never synced, never in backups), for data the app
/// encrypts at rest itself: the search index of decrypted messages.
public enum LumigramDeviceSecret {
    private static let service = "lumigram.encryption.device-secret"

    /// The secret named `name`, made on first use; nil when the Keychain can't be read now.
    public static func hex(_ name: String, create: Bool) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: name,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let hex = String(data: data, encoding: .utf8) {
            return hex
        }
        guard status == errSecItemNotFound, create else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        for index in bytes.indices {
            bytes[index] = 0
        }
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: name,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(hex.utf8),
        ]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? hex : nil
    }

    public static func remove(_ name: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: name,
        ]
        let _ = SecItemDelete(query as CFDictionary)
    }
}
