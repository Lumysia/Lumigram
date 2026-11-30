import Foundation
import LumigramBase
import LumigramCore

/// Contacts' keys and per-chat state for one account, in `<account>.json` in the app group.
///
/// If the file can't be read, chats that were encrypted must not quietly turn into plain ones: while it is
/// unreadable (before the first unlock) nothing is written and those chats count as unavailable; if it is damaged,
/// it is moved aside and those chats are marked `lost` until the user sets them up again. Which chats were
/// encrypted comes from the set published for TelegramCore, which lives in UserDefaults, not in this file.
final class LumigramEncryptionStore {
    private static let lock = NSLock()
    private static var stores: [Int64: LumigramEncryptionStore] = [:]

    /// The app's stores, one per account.
    static func shared(account: Int64) -> LumigramEncryptionStore {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let store = self.stores[account] {
            return store
        }
        let store = LumigramEncryptionStore(account: account, url: self.url(account: account), isOn: self.isOn)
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

    private static func isOn() -> Bool {
        return LumigramSettings.shared[.encryptedMessages]
    }

    /// Publishes every loaded account's encrypted chats again, after the feature was switched on or off.
    static func republishAll() {
        self.lock.lock()
        let stores = Array(self.stores.values)
        self.lock.unlock()
        if !self.isOn() {
            LumigramEncryptedChats.clearAll()
        }
        for store in stores {
            store.publish()
        }
    }

    /// The account logged out: who it had encrypted chats with doesn't stay on the device.
    static func removeAccount(_ account: Int64) {
        self.lock.lock()
        let store = self.stores.removeValue(forKey: account) ?? LumigramEncryptionStore(account: account, url: self.url(account: account), isOn: self.isOn)
        self.lock.unlock()
        store.removeAll()
    }

    let account: Int64
    private let url: URL?
    private let isOn: () -> Bool
    private let lock = NSLock()
    private var peers: [Int64: LumigramPeerKey] = [:]
    private var loaded = false

    init(account: Int64, url: URL?, isOn: @escaping () -> Bool) {
        self.account = account
        self.url = url
        self.isOn = isOn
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
    func peer(_ peerId: Int64) -> LumigramPeerKey {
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

    var all: [Int64: LumigramPeerKey] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        return self.peers
    }

    /// Changes one peer's entry and saves; returns the entry after the change. Nothing changes while the file
    /// can't be read.
    @discardableResult
    func update(_ peerId: Int64, _ f: (inout LumigramPeerKey) -> Void) -> LumigramPeerKey {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        guard self.loaded else {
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
        return entry
    }

    func publish() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.publishLocked()
    }

    private func publishLocked() {
        guard self.loaded else {
            return
        }
        let encrypted = self.isOn() ? Set(self.peers.filter { LumigramEncryptionRules.isEncrypted($0.value) }.keys) : []
        LumigramEncryptedChats.set(encrypted, account: self.account)
    }

    /// Forgets everything, including copies set aside as unreadable.
    func removeAll() {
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
