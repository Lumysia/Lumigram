import Foundation
import LumigramBase
import LumigramCore

/// Contacts' keys and per-chat state for one account, in `<account>.json` in the app group.
///
/// If the file can't be read, chats that were encrypted must not quietly turn into plain ones: while it is
/// unreadable (before the first unlock) nothing is written and those chats count as unavailable; if it is damaged,
/// it is moved aside and those chats are marked `lost` until the user sets them up again. Which chats were
/// encrypted comes from the set published for TelegramCore, which lives in UserDefaults, not in this file.
public final class LumigramEncryptionStore {
    private static let lock = NSLock()
    private static var stores: [Int64: LumigramEncryptionStore] = [:]

    /// The app's stores, one per account.
    public static func shared(account: Int64) -> LumigramEncryptionStore {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let store = self.stores[account] {
            return store
        }
        let store = LumigramEncryptionStore(account: account, url: self.url(account: account), retiredSwitch: self.retiredSwitch)
        self.stores[account] = store
        return store
    }

    private static func url(account: Int64) -> URL? {
        #if os(iOS)
        let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LumigramDefaults.appGroup)
        return directory?.appendingPathComponent("lumigram-encryption", isDirectory: true).appendingPathComponent("\(account).json")
        #else
        return nil
        #endif
    }

    public static let retiredSwitch = LumigramRetiredSwitch(defaults: LumigramDefaults.store)

    /// The account's entries as stored, read without changing anything: for the notification service, which runs
    /// beside the app. Nil when there are none or the file can't be read now.
    public static func storedEntries(account: Int64) -> [Int64: LumigramPeerKey]? {
        guard let url = self.url(account: account), let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([String: LumigramPeerKey].self, from: data) else {
            return nil
        }
        return Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in Int64(key).map { ($0, value) } })
    }

    /// The account logged out: who it had encrypted chats with doesn't stay on the device.
    public static func removeAccount(_ account: Int64) {
        self.lock.lock()
        let store = self.stores.removeValue(forKey: account) ?? LumigramEncryptionStore(account: account, url: self.url(account: account), retiredSwitch: self.retiredSwitch)
        self.lock.unlock()
        store.removeAll()
    }

    public let account: Int64
    private let url: URL?
    private let retiredSwitch: LumigramRetiredSwitch
    private let lock = NSLock()
    private var peers: [Int64: LumigramPeerKey] = [:]
    private var loaded = false

    public init(account: Int64, url: URL?, retiredSwitch: LumigramRetiredSwitch) {
        self.account = account
        self.url = url
        self.retiredSwitch = retiredSwitch
        self.lock.lock()
        self.loadIfNeeded()
        self.lock.unlock()
    }

    /// Call with the lock held.
    private func loadIfNeeded() {
        if self.loaded {
            return
        }
        guard let url = self.url, FileManager.default.fileExists(atPath: url.path) else {
            self.loaded = true
            self.retiredSwitch.moved(account: self.account)
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            return // protected until the first unlock, or a passing I/O error: try again on the next use
        }
        if let decoded = try? JSONDecoder().decode([String: LumigramPeerKey].self, from: data) {
            self.peers = Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in Int64(key).map { ($0, value) } })
            self.loaded = true
            if self.retiredSwitch.wasOff(account: self.account) {
                for peer in self.peers.keys {
                    LumigramEncryptionRules.keepUnencrypted(&self.peers[peer]!)
                }
                self.write()
                self.retiredSwitch.moved(account: self.account)
            } else {
                self.publishLocked()
            }
            return
        }
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        var lost = LumigramPeerKey()
        lost.lost = true
        self.peers = Dictionary(uniqueKeysWithValues: LumigramEncryptedChats.peers(account: self.account).map { ($0, lost) })
        self.loaded = true
        self.write()
        self.retiredSwitch.moved(account: self.account)
    }

    /// The chat's entry, and whether it can't be known right now.
    public func peer(_ peerId: Int64) -> LumigramPeerKey {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        if !self.loaded {
            var unknown = LumigramPeerKey()
            unknown.lost = LumigramEncryptedChats.peers(account: self.account).contains(peerId)
            return unknown
        }
        return self.peers[peerId] ?? LumigramPeerKey()
    }

    public var all: [Int64: LumigramPeerKey] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        return self.peers
    }

    /// Changes one peer's entry and saves; returns the entry after the change. Nothing changes while the file
    /// can't be read.
    @discardableResult
    public func update(_ peerId: Int64, _ f: (inout LumigramPeerKey) -> Void) -> LumigramPeerKey {
        self.lock.lock()
        self.loadIfNeeded()
        guard self.loaded else {
            self.lock.unlock()
            var unknown = LumigramPeerKey()
            unknown.lost = LumigramEncryptedChats.peers(account: self.account).contains(peerId)
            return unknown
        }
        var entry = self.peers[peerId] ?? LumigramPeerKey()
        let before = entry
        f(&entry)
        if entry != before {
            self.peers[peerId] = entry == LumigramPeerKey() ? nil : entry
            self.write()
        }
        self.lock.unlock()
        if LumigramEncryptionRules.changesShownMessages(before, entry) {
            LumigramEncryptionStore.changed?(self.account, peerId)
        }
        return entry
    }

    /// Called after a change to someone's entry that changes how their messages look (see
    /// `LumigramEncryptionRules.changesShownMessages`), outside the store's lock: account, peer.
    public static var changed: ((Int64, Int64) -> Void)?

    private func publishLocked() {
        guard self.loaded else {
            return
        }
        let encrypted = Set(self.peers.filter { LumigramEncryptionRules.isEncrypted($0.value) }.keys)
        LumigramEncryptedChats.set(encrypted, account: self.account)
    }

    /// Forgets everything, including copies set aside as unreadable.
    public func removeAll() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.peers = [:]
        self.loaded = true
        LumigramEncryptedChats.set([], account: self.account)
        guard let url = self.url else {
            return
        }
        let directory = url.deletingLastPathComponent()
        let prefix = url.deletingPathExtension().lastPathComponent + "."
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Call with the lock held, so writes land in the order of the changes.
    private func write() {
        self.publishLocked()
        guard let url = self.url else {
            return
        }
        let encoded = Dictionary(uniqueKeysWithValues: self.peers.map { ("\($0.key)", $0.value) })
        guard let data = try? JSONEncoder().encode(encoded) else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: [.atomic])
        #endif
    }
}

/// 480011 and 480181 had a switch for the whole feature, and while it was off, chats that had been encrypted sent
/// plain text. Where it was off, each account's encrypted chats are set to Send Unencrypted the first time its file
/// loads, so they encrypt again only when the user says so; the old value goes once every signed-in account moved.
public struct LumigramRetiredSwitch {
    public let defaults: UserDefaults
    private let key = LumigramDefaults.key("encryptedMessages")

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }
    private let movedKey = LumigramDefaults.key("encryptedMessagesMoved")

    private var movedAccounts: Set<Int64> {
        return Set(((self.defaults.array(forKey: self.movedKey) as? [NSNumber]) ?? []).map(\.int64Value))
    }

    /// Whether the switch was off and this account's chats haven't been moved yet.
    public func wasOff(account: Int64) -> Bool {
        return self.defaults.object(forKey: self.key) as? Bool == false && !self.movedAccounts.contains(account)
    }

    public func moved(account: Int64) {
        guard self.defaults.object(forKey: self.key) as? Bool == false, !self.movedAccounts.contains(account) else {
            return
        }
        self.defaults.set((self.movedAccounts.union([account])).sorted().map { NSNumber(value: $0) }, forKey: self.movedKey)
    }

    /// Drops the old value once every signed-in account's chats were moved (at once when it was on).
    public func finish(accounts: Set<Int64>) {
        if self.defaults.object(forKey: self.key) as? Bool == false && !accounts.isSubset(of: self.movedAccounts) {
            return
        }
        self.defaults.removeObject(forKey: self.key)
        self.defaults.removeObject(forKey: self.movedKey)
    }
}
