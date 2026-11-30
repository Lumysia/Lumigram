import Foundation
import Security

/// Own secret keys in the Keychain: one generic-password item per key, its account attribute
/// "<account>:<fingerprint>" so keys never collide (the first version stored one item as "<account>"). Readable after
/// the first unlock, so messages open without prompts; a key that doesn't sync stays on this device only, out of
/// device backups too.
struct LumigramKeychainBackend: LumigramKeyBackend {
    private static let service = "lumigram.encryption.secret-key"

    private func name(_ key: LumigramStoredKey, account: Int64) -> String {
        return key.fingerprint.map { "\(account):\($0)" } ?? "\(account)"
    }

    /// Exactly this item: the sync attribute is part of what identifies one.
    private func query(_ key: LumigramStoredKey, account: Int64) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: self.name(key, account: account),
            kSecAttrSynchronizable as String: NSNumber(value: key.synchronizable),
        ]
    }

    private static func encode(_ added: Double) -> Data {
        return Data(String(added).utf8)
    }

    func keys(account: Int64) -> [LumigramStoredKey]? {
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
            return LumigramStoredKey(fingerprint: fingerprint, secretKey: secretKey, synchronizable: synchronizable, added: added)
        }
    }

    func add(_ key: LumigramStoredKey, account: Int64) -> Bool {
        var item = self.query(key, account: account)
        item[kSecAttrAccessible as String] = key.synchronizable ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrGeneric as String] = Self.encode(key.added)
        item[kSecValueData as String] = Data(key.secretKey.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool {
        let update: [String: Any] = [kSecAttrGeneric as String: Self.encode(added)]
        return SecItemUpdate(self.query(key, account: account) as CFDictionary, update as CFDictionary) == errSecSuccess
    }

    func delete(_ key: LumigramStoredKey, account: Int64) -> Bool {
        return SecItemDelete(self.query(key, account: account) as CFDictionary) == errSecSuccess
    }
}
