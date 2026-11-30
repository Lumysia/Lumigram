import Foundation
import LumigramCore

// The decisions behind encrypted chats, in plain values so they are tested on Linux (Lumigram/Package.swift):
// when a chat encrypts, how key messages are trusted, and how own keys are stored and picked.

/// What this account knows about one chat partner's key. Kept in a file in the app group, never in Postbox.
struct LumigramPeerKey: Codable, Equatable {
    struct Key: Codable, Equatable {
        var fingerprint: String
        var publicKey: String
        /// The id of the message that carried this copy of the key, when known.
        var messageId: Int32?
    }

    /// Their key, trusted on first sight; it encrypts only once the user agreed to encrypt this chat (`enabled`).
    var key: Key?
    /// A different, newer key; it replaces `key` only when the user accepts it.
    var pending: Key?
    /// Keys this partner used before; a key message with one of them is history, not a change.
    var retired: [String] = []
    /// Keys the user kept out or forgot: never trusted on sight again, at most offered as `pending`.
    var rejected: [String] = []
    var verified = false
    /// The fingerprint of our own key the last time we sent it in this chat.
    var sentOwnKey: String?
    /// The user agreed to encrypted messages here: turned encryption on, or accepted their key.
    var enabled = false
    var sendUnencrypted = false
    /// This chat was encrypted but its keys couldn't be read back; nothing is sent until the user sets it up again.
    var lost = false

    init() {
    }
}

extension LumigramPeerKey {
    /// Fields missing from a file written by an earlier version take their defaults, so adding one never drops the
    /// keys already stored. Our key sent in a chat means the user agreed to encrypt it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decodeIfPresent(Key.self, forKey: .key)
        self.pending = try container.decodeIfPresent(Key.self, forKey: .pending)
        self.retired = try container.decodeIfPresent([String].self, forKey: .retired) ?? []
        self.rejected = try container.decodeIfPresent([String].self, forKey: .rejected) ?? []
        self.verified = try container.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        self.sentOwnKey = try container.decodeIfPresent(String.self, forKey: .sentOwnKey)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false || self.sentOwnKey != nil
        self.sendUnencrypted = try container.decodeIfPresent(Bool.self, forKey: .sendUnencrypted) ?? false
        self.lost = try container.decodeIfPresent(Bool.self, forKey: .lost) ?? false
    }
}

/// Whether the account's own key can encrypt and sign now.
enum LumigramOwnKeyCondition: Equatable {
    case usable
    case missing
    case expired
    /// Revoked, or without a usable encryption or signing key.
    case unusable
}

/// What a key message from the chat partner shows.
enum LumigramKeyBubble: Equatable {
    /// The key this chat encrypts with.
    case inUse(verified: Bool)
    /// Their key, not used until the user turns encryption on here.
    case offered
    /// A newer key that waits for the user.
    case changed
    /// A key they used before this one.
    case earlier
    /// A key the user kept out or forgot.
    case rejected
}

/// What Turn On does in a chat.
enum LumigramTurnOn: Equatable {
    /// Sends our key to the chat once the user agrees.
    case sendKey
    /// There's no key on this device yet: the same tap creates one, then sends it. With iCloud Keychain sync on, the
    /// key may be on its way from another device, and the confirmation says to wait for it in that case.
    case createKey(mayBeSyncing: Bool)
}

enum LumigramEncryptionRules {
    /// What Turn On does here, or nil when it isn't offered: encryption already runs in this chat, or the user's key
    /// is there but can't be used or read now (`own` nil: the Keychain is locked), so nothing is created over it.
    static func turnOnAction(_ entry: LumigramPeerKey, own: LumigramOwnKeyCondition?, keySync: Bool) -> LumigramTurnOn? {
        switch own {
        case .usable?:
            return !entry.enabled || entry.lost ? .sendKey : nil
        case .missing?:
            return .createKey(mayBeSyncing: keySync)
        case .expired?, .unusable?, nil:
            return nil
        }
    }

    /// The chat was encrypted while the old switch for the whole feature was off, which sent plain text there; it
    /// stays that way until the user turns encryption on again.
    static func keepUnencrypted(_ entry: inout LumigramPeerKey) {
        if entry.enabled {
            entry.sendUnencrypted = true
        }
    }

    /// Whether a key message can bring its author's key: the chat partner (a person or a bot) sent it in their own
    /// one-to-one chat themselves. Not a forward, not something posted through an inline bot (someone else wrote
    /// it), and nothing of our own, which also keeps Saved Messages out.
    static func bringsPartnerKey(incoming: Bool, author: Int64?, chat: Int64, trustedSender: Bool) -> Bool {
        return incoming && author == chat && trustedSender
    }

    /// A chat's state for sending. Encryption needs the user's agreement in this chat and their key; once it is
    /// on, a missing or expired own key stops sending instead of falling back to plain text.
    static func chatState(_ entry: LumigramPeerKey, own: LumigramOwnKeyCondition) -> LumigramEncryption.ChatState {
        if entry.lost {
            return .unavailable
        }
        guard entry.enabled, entry.key != nil, !entry.sendUnencrypted else {
            return .off
        }
        if own != .usable {
            return .unavailable
        }
        return entry.pending == nil ? .on : .paused
    }

    /// Chats whose text may leave only encrypted (see `LumigramEncryptedChats`).
    static func isEncrypted(_ entry: LumigramPeerKey) -> Bool {
        return self.chatState(entry, own: .usable) != .off
    }

    /// A key message from the chat partner, shown in the chat. Key messages are ordered by message id, not by the
    /// order they happen to be shown in: the chat opens at its newest messages.
    static func receiveKey(_ entry: inout LumigramPeerKey, fingerprint: String, publicKey: String, messageId: Int32) -> LumigramKeyBubble {
        let incoming = LumigramPeerKey.Key(fingerprint: fingerprint, publicKey: publicKey, messageId: messageId)
        let isNewer = { (key: LumigramPeerKey.Key) -> Bool in key.messageId.map { messageId > $0 } ?? true }
        guard let current = entry.key else {
            if entry.rejected.contains(fingerprint) {
                if entry.pending.map({ $0.fingerprint == fingerprint || isNewer($0) }) ?? true {
                    entry.pending = incoming
                }
                return .rejected
            }
            entry.key = incoming
            return entry.enabled ? .inUse(verified: entry.verified) : .offered
        }
        if current.fingerprint == fingerprint {
            // A newer copy of the same key (a new expiry date, a new subkey): the primary key signs it, so it is
            // as trustworthy as the copy it replaces.
            if isNewer(current) {
                entry.key = incoming
            }
            return entry.enabled ? .inUse(verified: entry.verified) : .offered
        }
        if let pending = entry.pending, pending.fingerprint == fingerprint {
            if isNewer(pending) {
                entry.pending = incoming
            }
            return .changed
        }
        if entry.retired.contains(fingerprint) {
            return .earlier
        }
        if let id = current.messageId, messageId < id {
            return .earlier
        }
        if entry.rejected.contains(fingerprint) {
            return .rejected
        }
        if let pending = entry.pending, !isNewer(pending) {
            return .earlier
        }
        entry.pending = incoming
        return .changed
    }

    static func useNewKey(_ entry: inout LumigramPeerKey) {
        guard let pending = entry.pending else {
            return
        }
        if let old = entry.key?.fingerprint, !entry.retired.contains(old) {
            entry.retired.append(old)
        }
        entry.rejected.removeAll { $0 == pending.fingerprint }
        entry.key = pending
        entry.pending = nil
        entry.verified = false
    }

    static func keepCurrentKey(_ entry: inout LumigramPeerKey) {
        guard let pending = entry.pending else {
            return
        }
        if !entry.rejected.contains(pending.fingerprint) {
            entry.rejected.append(pending.fingerprint)
        }
        entry.pending = nil
    }

    /// Forgets their key and this chat's encryption; the keys it knew are never trusted on sight again.
    static func forget(_ entry: inout LumigramPeerKey) {
        var rejected = entry.rejected
        for fingerprint in [entry.key?.fingerprint, entry.pending?.fingerprint].compactMap({ $0 }) + entry.retired where !rejected.contains(fingerprint) {
            rejected.append(fingerprint)
        }
        entry = LumigramPeerKey()
        entry.rejected = rejected
    }

    /// The user agreed to encrypt Saved Messages: they are encrypted to our own key, which is the chat's key.
    static func turnOnOwnChat(_ entry: inout LumigramPeerKey, ownFingerprint: String, ownPublicKey: String) {
        entry.key = LumigramPeerKey.Key(fingerprint: ownFingerprint, publicKey: ownPublicKey, messageId: nil)
        entry.pending = nil
        entry.verified = true
        self.turnOn(&entry, ownFingerprint: ownFingerprint)
    }

    /// The user agreed to encrypt this chat, and our key goes out to it.
    static func turnOn(_ entry: inout LumigramPeerKey, ownFingerprint: String) {
        entry.enabled = true
        entry.lost = false
        entry.sendUnencrypted = false
        entry.sentOwnKey = ownFingerprint
    }
}

// MARK: Own keys

/// One stored copy of an own secret key.
struct LumigramStoredKey: Equatable {
    var fingerprint: String?
    var secretKey: String
    var synchronizable: Bool
    /// When it was stored on the first device; the newest one is the key in use.
    var added: Double
}

/// Where own keys are kept: the Keychain in the app, memory in tests.
protocol LumigramKeyBackend {
    /// Every stored key of the account; nil when they can't be read now (before the first unlock).
    func keys(account: Int64) -> [LumigramStoredKey]?
    func add(_ key: LumigramStoredKey, account: Int64) -> Bool
    /// Marks an existing key as stored now, so it becomes the one in use again.
    func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool
    func delete(_ key: LumigramStoredKey, account: Int64) -> Bool
}

/// Own keys per account, several at a time: the newest encrypts and signs, all of them decrypt. Nothing is ever
/// deleted before its replacement is stored, and a new key never overwrites another.
struct LumigramOwnKeys {
    let backend: LumigramKeyBackend
    /// The fingerprint of a secret key, nil if it isn't one.
    let fingerprint: (String) -> String?
    let now: () -> Double

    /// The account's keys, the one in use first; nil when they can't be read now. Keys stored by the first
    /// version (one item per account, no fingerprint) are moved to the current form.
    func load(account: Int64) -> [LumigramStoredKey]? {
        guard var keys = self.backend.keys(account: account) else {
            return nil
        }
        for (index, key) in keys.enumerated() where key.fingerprint == nil {
            guard let fingerprint = self.fingerprint(key.secretKey) else {
                continue
            }
            var moved = key
            moved.fingerprint = fingerprint
            if keys.contains(where: { $0.fingerprint == fingerprint && $0.synchronizable == key.synchronizable }) || self.backend.add(moved, account: account) {
                let _ = self.backend.delete(key, account: account)
                keys[index] = moved
            }
        }
        var seen = Set<String>()
        return keys
            .filter { key in key.fingerprint.map { seen.insert($0).inserted } ?? true }
            .sorted { ($0.added, $0.fingerprint ?? "") > ($1.added, $1.fingerprint ?? "") }
    }

    /// Stores a key and makes it the one in use; the others stay for decrypting older messages.
    func save(secretKey: String, fingerprint: String, account: Int64, synchronizable: Bool) -> Bool {
        let key = LumigramStoredKey(fingerprint: fingerprint, secretKey: secretKey, synchronizable: synchronizable, added: self.now())
        if let existing = self.backend.keys(account: account)?.first(where: { $0.fingerprint == fingerprint }) {
            return self.backend.touch(existing, account: account, added: key.added)
        }
        return self.backend.add(key, account: account)
    }

    /// Moves every key to the sync setting: the new copy is stored first, the old one deleted only after that.
    func applySync(_ synchronizable: Bool, account: Int64) -> Bool {
        guard let keys = self.load(account: account) else {
            return false
        }
        var ok = true
        for key in keys where key.synchronizable != synchronizable {
            var moved = key
            moved.synchronizable = synchronizable
            if self.backend.add(moved, account: account) {
                let _ = self.backend.delete(key, account: account)
            } else {
                ok = false
            }
        }
        return ok
    }

    func removeAll(account: Int64) {
        for key in self.backend.keys(account: account) ?? [] {
            let _ = self.backend.delete(key, account: account)
        }
    }
}
