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
        let store = LumigramEncryptionStore(account: account, url: self.url(account: account))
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

    /// The account's entries as stored, read without changing anything: for the notification service, which runs
    /// beside the app. Nil when there are none or the file can't be read now.
    public static func storedEntries(account: Int64) -> [Int64: LumigramPeerKey]? {
        guard let url = self.url(account: account), let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([String: LumigramPeerKey].self, from: data) else {
            return nil
        }
        return Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in Int64(key).map { ($0, value) } })
    }

    /// Reset Encryption: every account's entries, the files of accounts not signed in now included.
    public static func removeEverything(accounts: [Int64]) {
        for account in accounts {
            self.removeAccount(account)
        }
        if let directory = self.url(account: 0)?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: directory)
        }
        LumigramEncryptedChats.removeAll()
    }

    /// The account logged out: who it had encrypted chats with doesn't stay on the device.
    public static func removeAccount(_ account: Int64) {
        self.lock.lock()
        let store = self.stores.removeValue(forKey: account) ?? LumigramEncryptionStore(account: account, url: self.url(account: account))
        self.lock.unlock()
        store.removeAll()
    }

    public let account: Int64
    private let url: URL?
    private let lock = NSLock()
    private var peers: [Int64: LumigramPeerKey] = [:]
    private var loaded = false

    public init(account: Int64, url: URL?) {
        self.account = account
        self.url = url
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
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            return // protected until the first unlock, or a passing I/O error: try again on the next use
        }
        if let decoded = try? JSONDecoder().decode([String: LumigramPeerKey].self, from: data) {
            self.peers = Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in Int64(key).map { ($0, value) } })
            self.loaded = true
            self.publishLocked()
            return
        }
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        var lost = LumigramPeerKey()
        lost.lost = true
        self.peers = Dictionary(uniqueKeysWithValues: LumigramEncryptedChats.peers(account: self.account).map { ($0, lost) })
        self.loaded = true
        self.write()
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
        let changed = entry != before
        if changed {
            entry = LumigramEncryptionSync.stamp(before: before, after: entry, now: Date().timeIntervalSince1970)
            self.peers[peerId] = entry
            self.write()
        }
        self.lock.unlock()
        if changed {
            LumigramEncryptionStore.published?(self.account, peerId, entry)
        }
        if LumigramEncryptionRules.changesShownMessages(before, entry) {
            LumigramEncryptionStore.changed?(self.account, peerId)
        }
        return entry
    }

    /// Merges the user's other devices' copies of entries (by peer) into this device's, and returns the peers whose
    /// entry changed. This device's own last copies (`mine`) bring back an entry it no longer has or couldn't read.
    @discardableResult
    public func merge(_ others: [Int64: [LumigramPeerKey]], mine: [Int64: LumigramPeerKey] = [:], mergeKeys: (String, String) -> String?) -> [Int64] {
        self.lock.lock()
        self.loadIfNeeded()
        guard self.loaded else {
            self.lock.unlock()
            return []
        }
        var copiesByPeer = others
        for (peerId, own) in mine where self.peers[peerId].map({ $0.lost }) ?? true {
            copiesByPeer[peerId, default: []].append(own)
        }
        var changes: [(Int64, LumigramPeerKey, LumigramPeerKey)] = []
        for (peerId, copies) in copiesByPeer.sorted(by: { $0.key < $1.key }) {
            let before = self.peers[peerId] ?? LumigramPeerKey()
            let after = LumigramEncryptionSync.merge(before, copies, mergeKeys: mergeKeys)
            if after != before {
                self.peers[peerId] = after
                changes.append((peerId, before, after))
            }
        }
        if !changes.isEmpty {
            self.write()
        }
        self.lock.unlock()
        for (peerId, before, after) in changes {
            LumigramEncryptionStore.published?(self.account, peerId, after)
            if LumigramEncryptionRules.changesShownMessages(before, after) {
                LumigramEncryptionStore.changed?(self.account, peerId)
            }
        }
        return changes.map(\.0)
    }

    /// This device's entries that its last synced copies (`mine`) don't show as they are now.
    public func unsent(mine: [Int64: LumigramPeerKey]) -> [(Int64, LumigramPeerKey)] {
        return self.all.filter { mine[$0.key] != LumigramEncryptionSync.shared($0.value) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Reset Encryption on another device at `time`: what was chosen here before it goes, what was chosen after it
    /// stays (`LumigramEncryptionSync.afterReset`), for the signed-in `accounts`; the files of other accounts go
    /// entirely. Returns the peers whose entry went, by account, or nil while a file can't be read yet.
    public static func clear(before time: Double, accounts: [Int64]) -> [Int64: [Int64]]? {
        var cleared: [Int64: [Int64]] = [:]
        for account in accounts {
            guard let peers = self.shared(account: account).clear(before: time) else {
                return nil
            }
            cleared[account] = peers
        }
        if let directory = self.url(account: 0)?.deletingLastPathComponent() {
            let kept = Set(accounts.map { "\($0).json" })
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where !kept.contains(name) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
        return cleared
    }

    public func clear(before time: Double) -> [Int64]? {
        self.lock.lock()
        self.loadIfNeeded()
        guard self.loaded else {
            self.lock.unlock()
            return nil
        }
        let before = self.peers
        let after = before.compactMapValues { LumigramEncryptionSync.afterReset($0, at: time) }
        if after != before {
            self.peers = after
            self.write()
        }
        self.lock.unlock()
        for (peerId, entry) in before where LumigramEncryptionRules.changesShownMessages(entry, after[peerId] ?? LumigramPeerKey()) {
            LumigramEncryptionStore.changed?(self.account, peerId)
        }
        return before.keys.filter { after[$0] == nil }.sorted()
    }

    /// Called after a change to someone's entry that changes how their messages look (see
    /// `LumigramEncryptionRules.changesShownMessages`), outside the store's lock: account, peer.
    public static var changed: ((Int64, Int64) -> Void)?

    /// Called after any change to an entry, made here or merged from another device, outside the store's lock:
    /// account, peer, the entry. The app sends it to the user's other devices.
    public static var published: ((Int64, Int64, LumigramPeerKey) -> Void)?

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
