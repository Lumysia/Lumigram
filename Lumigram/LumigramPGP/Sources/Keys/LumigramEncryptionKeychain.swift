import Foundation
import Security

/// Own secret keys in the Keychain: one generic-password item per key, its account attribute
/// "<account>:<fingerprint>" so keys never collide (the first version stored one item as "<account>"). Readable after
/// the first unlock, so messages open without prompts; a key that doesn't sync stays on this device only, out of
/// device backups too.
///
/// Items live in the app group's access group, which the notification service can read too, so notifications can show
/// decrypted text. Items from versions that used the app's own access group are moved there when read in the app.
public struct LumigramKeychainBackend: LumigramKeyBackend {
    private static let service = "lumigram.encryption.secret-key"
    private let accessGroup: String?

    /// `accessGroup`: the app group ("group.<bundle id>"); nil only in tests.
    public init(accessGroup: String?) {
        self.accessGroup = accessGroup
    }

    private func name(_ key: LumigramStoredKey, account: Int64) -> String {
        return key.fingerprint.map { "\(account):\($0)" } ?? "\(account)"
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

    private static func encode(_ added: Double) -> Data {
        return Data(String(added).utf8)
    }

    public func keys(account: Int64) -> [LumigramStoredKey]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            return nil
        }
        let prefix = "\(account):"
        return items.compactMap { item -> LumigramStoredKey? in
            guard let name = item[kSecAttrAccount as String] as? String, let data = item[kSecValueData as String] as? Data, let secretKey = String(data: data, encoding: .utf8) else {
                return nil
            }
            let fingerprint: String?
            if name == "\(account)" {
                fingerprint = nil
            } else if name.hasPrefix(prefix) {
                fingerprint = String(name.dropFirst(prefix.count))
            } else {
                return nil
            }
            let synchronizable = (item[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue ?? false
            let added = (item[kSecAttrGeneric as String] as? Data).flatMap { String(data: $0, encoding: .utf8) }.flatMap(Double.init) ?? 0.0
            let key = LumigramStoredKey(fingerprint: fingerprint, secretKey: secretKey, synchronizable: synchronizable, added: added)
            if let group = self.accessGroup, let current = item[kSecAttrAccessGroup as String] as? String, current != group {
                // Added first, removed after: the key is never missing from the Keychain.
                if self.add(key, account: account) || self.exists(key, account: account) {
                    let _ = SecItemDelete(self.query(key, account: account, group: current) as CFDictionary)
                }
            }
            return key
        }
    }

    private func exists(_ key: LumigramStoredKey, account: Int64) -> Bool {
        return SecItemCopyMatching(self.query(key, account: account, group: self.accessGroup) as CFDictionary, nil) == errSecSuccess
    }

    public func add(_ key: LumigramStoredKey, account: Int64) -> Bool {
        var item = self.query(key, account: account, group: self.accessGroup)
        item[kSecAttrAccessible as String] = key.synchronizable ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrGeneric as String] = Self.encode(key.added)
        item[kSecValueData as String] = Data(key.secretKey.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    public func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool {
        let update: [String: Any] = [kSecAttrGeneric as String: Self.encode(added)]
        return SecItemUpdate(self.query(key, account: account, group: self.accessGroup) as CFDictionary, update as CFDictionary) == errSecSuccess
    }

    public func replace(_ key: LumigramStoredKey, secretKey: String, account: Int64) -> Bool {
        let update: [String: Any] = [kSecValueData as String: Data(secretKey.utf8)]
        return SecItemUpdate(self.query(key, account: account, group: self.accessGroup) as CFDictionary, update as CFDictionary) == errSecSuccess
    }

    public func delete(_ key: LumigramStoredKey, account: Int64) -> Bool {
        return SecItemDelete(self.query(key, account: account, group: self.accessGroup) as CFDictionary) == errSecSuccess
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
        bytes.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) }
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
