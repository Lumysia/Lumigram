import Foundation
import Security
import LumigramBase
import LumigramCore

/// The account's own secret key: one Keychain item per Telegram account, readable after the first unlock (messages
/// decrypt without prompts, like iMessage), synced through iCloud Keychain when that setting is on.
enum LumigramOwnKey {
    private static let service = "lumigram.encryption.secret-key"
    private static let lock = NSLock()
    private static var cache: [Int64: String] = [:]

    private static func query(account: Int64) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: "\(account)",
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
    }

    static func load(account: Int64) -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let cached = self.cache[account] {
            return cached
        }
        var query = self.query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        self.cache[account] = key
        return key
    }

    @discardableResult
    static func save(_ key: String, account: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        SecItemDelete(self.query(account: account) as CFDictionary)
        var item = self.query(account: account)
        item[kSecAttrSynchronizable as String] = NSNumber(value: LumigramSettings.shared[.encryptionKeySync])
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        item[kSecValueData as String] = Data(key.utf8)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            self.cache[account] = nil
            return false
        }
        self.cache[account] = key
        return true
    }

    static func delete(account: Int64) {
        self.lock.lock()
        defer { self.lock.unlock() }
        SecItemDelete(self.query(account: account) as CFDictionary)
        self.cache[account] = nil
    }

    /// Saves the key again so the item follows the iCloud Keychain setting.
    static func applySyncSetting(account: Int64) {
        if let key = self.load(account: account) {
            self.save(key, account: account)
        }
    }

    /// Forgets the in-memory copy; the next use reads the Keychain again.
    static func forgetCached() {
        self.lock.lock()
        self.cache = [:]
        self.lock.unlock()
    }
}

/// What this account knows about one chat partner's key. Kept in a file in the app group, never in Postbox.
struct LumigramPeerKey: Codable, Equatable {
    struct Key: Codable, Equatable {
        var fingerprint: String
        var publicKey: String
    }

    /// The key in use, trusted on first use.
    var key: Key?
    /// A different key that arrived later; it replaces `key` only when the user accepts it.
    var pending: Key?
    /// Keys this partner used before; a key message with one of them is history, not a change.
    var retired: [String] = []
    var verified = false
    /// The fingerprint of our own key the last time we sent it in this chat.
    var sentOwnKey: String?
    /// The user turned encryption on in this chat (sent their key), or it came on by receiving a key.
    var enabled = false
    var sendUnencrypted = false
}

extension LumigramPeerKey {
    /// Fields missing from a file written by an earlier version take their defaults, so adding one never drops the
    /// keys already stored.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decodeIfPresent(Key.self, forKey: .key)
        self.pending = try container.decodeIfPresent(Key.self, forKey: .pending)
        self.retired = try container.decodeIfPresent([String].self, forKey: .retired) ?? []
        self.verified = try container.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        self.sentOwnKey = try container.decodeIfPresent(String.self, forKey: .sentOwnKey)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.sendUnencrypted = try container.decodeIfPresent(Bool.self, forKey: .sendUnencrypted) ?? false
    }
}

/// Contacts' keys and per-chat state for one account.
final class LumigramEncryptionStore {
    private static let lock = NSLock()
    private static var stores: [Int64: LumigramEncryptionStore] = [:]

    static func shared(account: Int64) -> LumigramEncryptionStore {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let store = self.stores[account] {
            return store
        }
        let store = LumigramEncryptionStore(account: account)
        self.stores[account] = store
        return store
    }

    let account: Int64
    private let lock = NSLock()
    private var peers: [Int64: LumigramPeerKey]
    private let url: URL?

    private init(account: Int64) {
        self.account = account
        let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LumigramDefaults.appGroup)?.appendingPathComponent("lumigram-encryption", isDirectory: true)
        self.url = directory?.appendingPathComponent("\(account).json")
        if let url = self.url, let data = try? Data(contentsOf: url), let peers = try? JSONDecoder().decode([String: LumigramPeerKey].self, from: data) {
            self.peers = Dictionary(uniqueKeysWithValues: peers.compactMap { key, value in Int64(key).map { ($0, value) } })
        } else {
            self.peers = [:]
        }
    }

    func peer(_ peerId: Int64) -> LumigramPeerKey {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.peers[peerId] ?? LumigramPeerKey()
    }

    var all: [Int64: LumigramPeerKey] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.peers
    }

    /// Changes one peer's entry and saves; returns the entry after the change.
    @discardableResult
    func update(_ peerId: Int64, _ f: (inout LumigramPeerKey) -> Void) -> LumigramPeerKey {
        self.lock.lock()
        var entry = self.peers[peerId] ?? LumigramPeerKey()
        let before = entry
        f(&entry)
        if entry == before {
            self.lock.unlock()
            return entry
        }
        self.peers[peerId] = entry == LumigramPeerKey() ? nil : entry
        let snapshot = self.peers
        self.lock.unlock()
        self.write(snapshot)
        return entry
    }

    func removeAll() {
        self.lock.lock()
        self.peers = [:]
        self.lock.unlock()
        self.write([:])
    }

    private func write(_ peers: [Int64: LumigramPeerKey]) {
        LumigramLocalDrafts.set(Set(peers.filter { $0.value.key != nil && !$0.value.sendUnencrypted }.keys), account: self.account)
        guard let url = self.url else {
            return
        }
        let encoded = Dictionary(uniqueKeysWithValues: peers.map { ("\($0.key)", $0.value) })
        guard let data = try? JSONEncoder().encode(encoded) else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
