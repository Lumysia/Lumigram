import Foundation
import Security
import LumigramBase
import LumigramCore

/// What syncs end-to-end encrypted between the user's devices, as synchronizable items in the app group's access
/// group in iCloud Keychain: each device's copy of every encryption entry (`<account>:<peer>:<device>`) and the time
/// of the last Reset Encryption (`reset`), and in a service of their own, each device's copy of the settings that
/// decide what encryption trusts or shows (`<device>`). A device writes only its own items, so two devices never
/// overwrite each other, and merges the rest (`LumigramEncryptionSync`, `LumigramSettingsSync`).
///
/// Entries sync while the Keychain sync choice of Your Key is on, like the keys themselves; settings follow Sync
/// Settings.
public enum LumigramSyncKeychain {
    private static let entries = "lumigram.sync"
    private static let settingsService = "lumigram.sync.settings"
    private static let queue = DispatchQueue(label: "lumigram.sync")
    /// The time of the last reset this device took part in: copies written before it are ignored.
    private static let generationKey = LumigramDefaults.key("syncGeneration")

    private static var device: String {
        return LumigramSettingsSync.deviceId
    }

    private static var generation: Double {
        get { LumigramDefaults.store.double(forKey: self.generationKey) }
        set { LumigramDefaults.store.set(newValue, forKey: self.generationKey) }
    }

    private static var syncsEntries: Bool {
        return LumigramSettings.shared[.encryptionKeySync]
    }

    // MARK: Entries

    /// Sends this device's copy of one entry.
    public static func publish(account: Int64, peer: Int64, entry: LumigramPeerKey) {
        guard self.syncsEntries, let data = try? JSONEncoder().encode(LumigramEncryptionSync.shared(entry)) else {
            return
        }
        self.queue.async {
            let _ = self.write(self.entries, "\(account):\(peer):\(self.device)", data: data, generation: self.generation)
        }
    }

    /// Merges the other devices' copies into the signed-in accounts' entries and sends this device's copies that are
    /// missing or out of date there. A reset made on another device since the last look runs `reset` first, which
    /// clears everything encryption keeps on this device. `merged` gets the accounts where something changed.
    public static func pull(accounts: [Int64], mergeKeys: @escaping (String, String) -> String?, reset: @escaping () -> Void, merged: @escaping ([Int64]) -> Void) {
        guard self.syncsEntries else {
            return
        }
        self.queue.async {
            guard let items = self.read(self.entries) else {
                return
            }
            if let marker = items.first(where: { $0.name == "reset" }).flatMap({ Double(String(decoding: $0.data, as: UTF8.self)) }), marker > self.generation {
                self.generation = marker
                reset()
                return
            }
            let decoder = JSONDecoder()
            var changed: [Int64] = []
            for account in accounts {
                var others: [Int64: [LumigramPeerKey]] = [:]
                var mine: [Int64: LumigramPeerKey] = [:]
                for item in items where item.generation >= self.generation {
                    let parts = item.name.split(separator: ":")
                    guard parts.count == 3, Int64(parts[0]) == account, let peer = Int64(parts[1]), let entry = try? decoder.decode(LumigramPeerKey.self, from: item.data) else {
                        continue
                    }
                    if parts[2] == self.device {
                        mine[peer] = entry
                    } else {
                        others[peer, default: []].append(entry)
                    }
                }
                let store = LumigramEncryptionStore.shared(account: account)
                let peers = Set(store.merge(others, mergeKeys: mergeKeys))
                for (peer, entry) in store.all where !peers.contains(peer) && mine[peer] != LumigramEncryptionSync.shared(entry) {
                    self.publish(account: account, peer: peer, entry: entry)
                }
                if !peers.isEmpty {
                    changed.append(account)
                }
            }
            if !changed.isEmpty {
                merged(changed)
            }
        }
    }

    /// This device's copies of entries go (of one account, or all): sync was turned off, or the account logged out.
    public static func removeOwn(account: Int64?) {
        self.queue.async {
            for item in self.read(self.entries) ?? [] {
                let parts = item.name.split(separator: ":")
                if parts.count == 3, parts[2] == self.device, account.map({ Int64(parts[0]) == $0 }) ?? true {
                    self.delete(self.entries, item.name)
                }
            }
        }
    }

    /// Reset Encryption: every device's copies go, and the others clear their encryption state when they see it.
    public static func resetEverywhere() {
        self.queue.async {
            for item in self.read(self.entries) ?? [] {
                self.delete(self.entries, item.name)
            }
            let now = Date().timeIntervalSince1970
            self.generation = now
            let _ = self.write(self.entries, "reset", data: Data(String(now).utf8), generation: now)
        }
    }

    // MARK: Settings

    /// The settings `LumigramSettings.sync` sends through iCloud Keychain: one item per device, each setting as
    /// `{v, t}`; the latest of all devices counts.
    public static func settings() -> LumigramSettingsSync.Remote {
        let decode = { (data: Data) -> [String: [String: Any]] in
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: [String: Any]] ?? [:]
        }
        return LumigramSettingsSync.Remote(read: {
            var values: [String: (value: Any, time: Double)] = [:]
            for item in self.read(self.settingsService) ?? [] {
                for (name, stamped) in decode(item.data) {
                    if let value = stamped["v"], let time = stamped["t"] as? Double, time > values[name]?.time ?? -.infinity {
                        values[name] = (value, time)
                    }
                }
            }
            return values
        }, write: { name, value, time in
            self.queue.async {
                var settings = self.read(self.settingsService)?.first(where: { $0.name == self.device }).map { decode($0.data) } ?? [:]
                settings[name] = ["v": value, "t": time]
                if let data = try? PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0) {
                    let _ = self.write(self.settingsService, self.device, data: data, generation: 0)
                }
            }
        })
    }

    // MARK: Items

    private static func base(_ service: String, _ name: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kCFBooleanTrue as Any,
            kSecAttrAccessGroup as String: LumigramDefaults.appGroup,
        ]
        if let name {
            query[kSecAttrAccount as String] = name
        }
        return query
    }

    private static func read(_ service: String) -> [(name: String, data: Data, generation: Double)]? {
        var query = self.base(service)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            return nil
        }
        return items.compactMap { item in
            guard let name = item[kSecAttrAccount as String] as? String, let data = item[kSecValueData as String] as? Data else {
                return nil
            }
            let generation = (item[kSecAttrGeneric as String] as? Data).flatMap { Double(String(decoding: $0, as: UTF8.self)) } ?? 0.0
            return (name: name, data: data, generation: generation)
        }
    }

    private static func write(_ service: String, _ name: String, data: Data, generation: Double) -> Bool {
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrGeneric as String: Data(String(generation).utf8),
        ]
        let status = SecItemUpdate(self.base(service, name) as CFDictionary, update as CFDictionary)
        if status != errSecItemNotFound {
            return status == errSecSuccess
        }
        var item = self.base(service, name).merging(update) { $1 }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func delete(_ service: String, _ name: String) {
        let _ = SecItemDelete(self.base(service, name) as CFDictionary)
    }
}
