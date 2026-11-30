import Foundation
import LumigramCore

// The decisions behind encrypted chats, in plain values so they are tested on Linux (Lumigram/Package.swift):
// when a chat encrypts, how key messages are trusted, and how own keys are stored and picked.

/// What this account knows about one chat partner's key. Kept in a file in the app group, never in Postbox.
public struct LumigramPeerKey: Codable, Equatable {
    public struct Key: Codable, Equatable {
        public var fingerprint: String
        public var publicKey: String
        /// The id of the message that carried this copy of the key, when known.
        public var messageId: Int32?

        public init(fingerprint: String, publicKey: String, messageId: Int32?) {
            self.fingerprint = fingerprint
            self.publicKey = publicKey
            self.messageId = messageId
        }
    }

    /// Their key, trusted on first sight; it encrypts only once the user agreed to encrypt this chat (`enabled`).
    public var key: Key?
    /// A different, newer key waiting for the user (only with Warn on Every Key Change); otherwise a new key takes
    /// over at once, like in Signal, and the chat says so.
    public var pending: Key?
    /// The key a change replaced without asking, so Keep Previous Key can go back to it.
    public var replaced: Key?
    /// Keys this partner used before; a key message with one of them is history, not a change.
    public var retired: [String] = []
    /// Those earlier keys themselves, so their older messages still show as signed by them.
    public var retiredKeys: [Key] = []
    /// Keys the user kept out or forgot: never trusted on sight again, at most offered as `pending`.
    public var rejected: [String] = []
    /// The safety code was compared with theirs.
    public var verified = false
    /// The user tapped Trust on this key. One person has one entry, so trust given in any chat counts in all.
    public var trusted = false
    /// Strict mode for this chat: only trusted keys (Trust, or verified) are encrypted to, and a changed key waits.
    public var strict = false
    /// The fingerprint of our own key the last time we sent it in this chat.
    public var sentOwnKey: String?
    /// Our key sent with Send My Key, without turning encryption on (`sentOwnKey` means it is on).
    public var offeredOwnKey: String?
    /// The user agreed to encrypted messages here: turned encryption on, or accepted their key.
    public var enabled = false
    public var sendUnencrypted = false
    /// This chat was encrypted but its keys couldn't be read back; nothing is sent until the user sets it up again.
    public var lost = false
    /// A group, encrypted to every member's key (members' keys live in their own entries).
    public var isGroup = false

    public init() {
    }
}

extension LumigramPeerKey {
    /// Fields missing from a file written by an earlier version take their defaults, so adding one never drops the
    /// keys already stored. Our key sent in a chat means the user agreed to encrypt it.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decodeIfPresent(Key.self, forKey: .key)
        self.pending = try container.decodeIfPresent(Key.self, forKey: .pending)
        self.replaced = try container.decodeIfPresent(Key.self, forKey: .replaced)
        self.retired = try container.decodeIfPresent([String].self, forKey: .retired) ?? []
        self.retiredKeys = try container.decodeIfPresent([Key].self, forKey: .retiredKeys) ?? []
        self.rejected = try container.decodeIfPresent([String].self, forKey: .rejected) ?? []
        self.verified = try container.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        self.trusted = try container.decodeIfPresent(Bool.self, forKey: .trusted) ?? false
        self.strict = try container.decodeIfPresent(Bool.self, forKey: .strict) ?? false
        self.sentOwnKey = try container.decodeIfPresent(String.self, forKey: .sentOwnKey)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false || self.sentOwnKey != nil
        self.offeredOwnKey = try container.decodeIfPresent(String.self, forKey: .offeredOwnKey)
        self.sendUnencrypted = try container.decodeIfPresent(Bool.self, forKey: .sendUnencrypted) ?? false
        self.lost = try container.decodeIfPresent(Bool.self, forKey: .lost) ?? false
        self.isGroup = try container.decodeIfPresent(Bool.self, forKey: .isGroup) ?? false
    }
}

/// Whether the account's own key can encrypt and sign now.
public enum LumigramOwnKeyCondition: Equatable {
    case usable
    case missing
    case expired
    /// Revoked, or without a usable encryption or signing key.
    case unusable
}

/// What a key message from the chat partner shows.
public enum LumigramKeyBubble: Equatable {
    /// The key this chat encrypts with.
    case inUse(verified: Bool)
    /// Their key, not used until the user turns encryption on here.
    case offered
    /// Their key, known from an exchange of keys here, while encryption is off.
    case known(verified: Bool)
    /// A newer key that waits for the user.
    case changed
    /// A newer key that took over; the chat says so, and the user can verify it or go back.
    case switched
    /// A key they used before this one.
    case earlier
    /// A key the user kept out or forgot.
    case rejected
}

/// Whose key made a verified signature on one of their messages.
public enum LumigramSignerKey: Equatable {
    /// Their key, or one they used before: the message is theirs.
    case theirs
    /// Their key, in strict mode before the user trusted it.
    case notTrusted
    /// Their changed key that waits for the user.
    case newKey
}

/// What Turn On does in a chat.
public enum LumigramTurnOn: Equatable {
    /// Sends our key to the chat once the user agrees.
    case sendKey
    /// There's no key on this device yet: the same tap creates one, then sends it. With iCloud Keychain sync on, the
    /// key may be on its way from another device, and the confirmation says to wait for it in that case.
    case createKey(mayBeSyncing: Bool)
}

public enum LumigramEncryptionRules {
    /// What Turn On does here, or nil when it isn't offered: encryption already runs in this chat, or the user's key
    /// is there but can't be used or read now (`own` nil: the Keychain is locked), so nothing is created over it.
    public static func turnOnAction(_ entry: LumigramPeerKey, own: LumigramOwnKeyCondition?, keySync: Bool) -> LumigramTurnOn? {
        switch own {
        case .usable?:
            return !entry.enabled || entry.lost || entry.sendUnencrypted ? .sendKey : nil
        case .missing?:
            return .createKey(mayBeSyncing: keySync)
        case .expired?, .unusable?, nil:
            return nil
        }
    }

    /// The chat was encrypted while the old switch for the whole feature was off, which sent plain text there; it
    /// stays that way until the user turns encryption on again.
    public static func keepUnencrypted(_ entry: inout LumigramPeerKey) {
        if entry.enabled {
            entry.sendUnencrypted = true
        }
    }

    /// Whether a key message can bring its author's key: the chat partner (a person or a bot) sent it in their own
    /// one-to-one chat themselves. Not a forward, not something posted through an inline bot (someone else wrote
    /// it), and nothing of our own, which also keeps Saved Messages out.
    public static func bringsPartnerKey(incoming: Bool, author: Int64?, chat: Int64, trustedSender: Bool) -> Bool {
        return incoming && author == chat && trustedSender
    }

    /// A chat's state for sending. Encryption needs the user's agreement in this chat and their key; once it is
    /// on, a missing or expired own key stops sending instead of falling back to plain text.
    public static func chatState(_ entry: LumigramPeerKey, own: LumigramOwnKeyCondition) -> LumigramEncryption.ChatState {
        if entry.lost {
            return .unavailable
        }
        guard entry.enabled, entry.key != nil, !entry.sendUnencrypted else {
            return .off
        }
        if own != .usable {
            return .unavailable
        }
        if entry.strict && !self.isTrusted(entry) {
            return .paused
        }
        return entry.pending == nil ? .on : .paused
    }

    /// Chats whose text may leave only encrypted (see `LumigramEncryptedChats`).
    public static func isEncrypted(_ entry: LumigramPeerKey) -> Bool {
        if entry.isGroup {
            return entry.lost || (entry.enabled && !entry.sendUnencrypted)
        }
        return self.chatState(entry, own: .usable) != .off
    }

    /// Groups encrypt for at most this many other members (200 people with us): the whole member list has to be
    /// known, and that is one page of it from the server. A message that doesn't fit inline goes as a file.
    public static let maxGroupMembers = 199

    /// Whether a group member gets the group's messages: they shared a key that isn't waiting for the user, and in
    /// strict mode it is trusted.
    public static func receivesGroupMessages(_ member: LumigramPeerKey, group: LumigramPeerKey) -> Bool {
        return member.key != nil && member.pending == nil && (!group.strict || self.isTrusted(member))
    }

    /// A group's state: encrypted to the members who get its messages, leaving out the others (they can't read it,
    /// and the group's Encryption screen and Encryption Info say who); someone joining never stops it. Nobody to
    /// encrypt to stops it. `members` are the other members' entries, nil while the member list isn't known.
    public static func groupState(_ group: LumigramPeerKey, members: [LumigramPeerKey]?, own: LumigramOwnKeyCondition) -> LumigramEncryption.ChatState {
        if group.lost {
            return .unavailable
        }
        guard group.enabled, !group.sendUnencrypted else {
            return .off
        }
        guard let members, members.count <= self.maxGroupMembers, own == .usable else {
            return .unavailable
        }
        return members.contains(where: { self.receivesGroupMessages($0, group: group) }) ? .on : .missingKeys
    }

    /// The user agreed to encrypt this group; our key goes out to it.
    public static func turnOnGroup(_ entry: inout LumigramPeerKey, ownFingerprint: String, strict: Bool = false) {
        entry.isGroup = true
        self.turnOn(&entry, ownFingerprint: ownFingerprint, strict: strict)
    }

    /// Whether a key message in a group brings its author's key: they sent it themselves, in their own name.
    public static func bringsMemberKey(incoming: Bool, author: Int64?, chat: Int64, trustedSender: Bool) -> Bool {
        return incoming && author != nil && author != chat && trustedSender
    }

    /// A key message from the chat partner, shown in the chat. Key messages are ordered by message id, not by the
    /// order they happen to be shown in: the chat opens at its newest messages.
    /// `autoAccept`: a new key takes over at once (Signal's way) and the bubble says it changed; otherwise it waits
    /// for the user (Warn on Every Key Change). A key the user rejected never takes over on its own.
    public static func receiveKey(_ entry: inout LumigramPeerKey, fingerprint: String, publicKey: String, messageId: Int32, vouchedByCurrent: Bool = false, autoAccept: Bool = false) -> LumigramKeyBubble {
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
            return self.bubble(entry)
        }
        if current.fingerprint == fingerprint {
            // A newer copy of the same key (a new expiry date, a new subkey): the primary key signs it, so it is
            // as trustworthy as the copy it replaces.
            if isNewer(current) {
                entry.key = incoming
            }
            return self.bubble(entry)
        }
        if entry.retired.contains(fingerprint) {
            return .earlier
        }
        if let id = current.messageId, messageId < id {
            return .earlier
        }
        // Their key in use certified this one: the same person moved to a new key (another device of theirs, or a
        // key they imported), which only the holder of the current key can say. It takes over without a warning.
        if vouchedByCurrent, !entry.rejected.contains(fingerprint) {
            self.retire(&entry, current)
            entry.key = incoming
            if entry.pending?.fingerprint == fingerprint {
                entry.pending = nil
            }
            return self.bubble(entry)
        }
        if let pending = entry.pending, pending.fingerprint == fingerprint {
            if isNewer(pending) {
                entry.pending = incoming
            }
            return .changed
        }
        if entry.rejected.contains(fingerprint) {
            return .rejected
        }
        if autoAccept {
            if let pending = entry.pending, !isNewer(pending) {
                return .earlier
            }
            self.retire(&entry, current)
            entry.replaced = current
            entry.key = incoming
            entry.pending = nil
            entry.verified = false
            entry.trusted = false
            return .switched
        }
        if let pending = entry.pending, !isNewer(pending) {
            return .earlier
        }
        entry.pending = incoming
        return .changed
    }

    /// What their current key's message shows: in use, known (keys exchanged, encryption off), or an offer.
    private static func bubble(_ entry: LumigramPeerKey) -> LumigramKeyBubble {
        if entry.enabled && !entry.sendUnencrypted {
            return .inUse(verified: entry.verified)
        }
        if entry.offeredOwnKey != nil || entry.sentOwnKey != nil {
            return .known(verified: entry.verified)
        }
        return .offered
    }

    /// The keys their signatures are checked against: their key whether or not this chat encrypts now, the keys
    /// they used before, and a changed key waiting for the user.
    public static func signatureKeys(_ entry: LumigramPeerKey) -> [LumigramPeerKey.Key] {
        return [entry.key, entry.pending].compactMap { $0 } + entry.retiredKeys
    }

    /// Which of their keys made a signature; nil for a key we don't hold for them. Turning encryption off changes
    /// nothing here: their key stays theirs. `strict`: the chat's strict mode.
    public static func signerKey(_ entry: LumigramPeerKey, fingerprint: String, strict: Bool) -> LumigramSignerKey? {
        if ([entry.key].compactMap { $0 } + entry.retiredKeys).contains(where: { $0.fingerprint == fingerprint }) {
            return strict && !self.isTrusted(entry) ? .notTrusted : .theirs
        }
        if entry.pending?.fingerprint == fingerprint {
            return .newKey
        }
        return nil
    }

    /// Whether a change to someone's entry changes how their messages and key messages look (lock marks, key
    /// bubbles), so the chats showing them draw them again. A newer copy of the same key doesn't.
    public static func changesShownMessages(_ before: LumigramPeerKey, _ after: LumigramPeerKey) -> Bool {
        let look = { (entry: LumigramPeerKey) -> [String] in
            return [
                entry.key?.fingerprint ?? "-", entry.pending?.fingerprint ?? "-", entry.replaced?.fingerprint ?? "-",
                entry.retiredKeys.map(\.fingerprint).joined(separator: ","), entry.rejected.joined(separator: ","),
                "\(entry.verified)\(entry.trusted)\(entry.strict)\(entry.enabled)\(entry.sendUnencrypted)\(entry.lost)",
                "\(entry.sentOwnKey != nil || entry.offeredOwnKey != nil)",
            ]
        }
        return look(before) != look(after)
    }

    /// Turn On sends nothing and needs no confirmation: both keys are known here already (keys were exchanged, or
    /// the chat was on before and turned off).
    public static func turnsOnWithoutSending(_ entry: LumigramPeerKey, ownVersion: String) -> Bool {
        return !entry.isGroup && entry.key != nil && entry.pending == nil && (entry.offeredOwnKey == ownVersion || entry.sentOwnKey == ownVersion)
    }

    /// Turn Off: what we send isn't encrypted any more; their key, its trust and the keys already exchanged stay, so
    /// turning it on again takes one tap and sends nothing.
    public static func turnOff(_ entry: inout LumigramPeerKey) {
        guard !entry.isGroup else {
            entry.enabled = false
            entry.sendUnencrypted = false
            return
        }
        entry.enabled = false
        entry.sendUnencrypted = false
        if let sent = entry.sentOwnKey {
            entry.offeredOwnKey = sent
        }
        entry.sentOwnKey = nil
    }

    private static func retire(_ entry: inout LumigramPeerKey, _ old: LumigramPeerKey.Key) {
        if !entry.retired.contains(old.fingerprint) {
            entry.retired.append(old.fingerprint)
        }
        if !entry.retiredKeys.contains(where: { $0.fingerprint == old.fingerprint }) {
            entry.retiredKeys.append(old)
        }
    }

    public static func useNewKey(_ entry: inout LumigramPeerKey) {
        guard let pending = entry.pending else {
            return
        }
        if let old = entry.key {
            self.retire(&entry, old)
        }
        entry.rejected.removeAll { $0 == pending.fingerprint }
        entry.key = pending
        entry.pending = nil
        entry.verified = false
        entry.trusted = true
    }

    /// Whether their key counts as trusted: the user tapped Trust or compared the safety code.
    public static func isTrusted(_ entry: LumigramPeerKey) -> Bool {
        return entry.key != nil && (entry.trusted || entry.verified)
    }

    /// Trust (strict mode): their key as it is now, including a change, which stops being undoable.
    public static func trust(_ entry: inout LumigramPeerKey) {
        guard entry.key != nil else {
            return
        }
        entry.trusted = true
        entry.replaced = nil
    }

    /// Goes back to the key a change replaced without asking; the new one is never trusted on sight again.
    public static func keepPreviousKey(_ entry: inout LumigramPeerKey) {
        guard let previous = entry.replaced, let current = entry.key else {
            return
        }
        if !entry.rejected.contains(current.fingerprint) {
            entry.rejected.append(current.fingerprint)
        }
        entry.retired.removeAll { $0 == previous.fingerprint }
        entry.retiredKeys.removeAll { $0.fingerprint == previous.fingerprint }
        entry.key = previous
        entry.replaced = nil
    }

    public static func keepCurrentKey(_ entry: inout LumigramPeerKey) {
        guard let pending = entry.pending else {
            return
        }
        if !entry.rejected.contains(pending.fingerprint) {
            entry.rejected.append(pending.fingerprint)
        }
        entry.pending = nil
    }

    /// Forgets their key and this chat's encryption; the keys it knew are never trusted on sight again.
    public static func forget(_ entry: inout LumigramPeerKey) {
        var rejected = entry.rejected
        for fingerprint in [entry.key?.fingerprint, entry.pending?.fingerprint].compactMap({ $0 }) + entry.retired where !rejected.contains(fingerprint) {
            rejected.append(fingerprint)
        }
        entry = LumigramPeerKey()
        entry.rejected = rejected
    }

    /// The user agreed to encrypt Saved Messages: they are encrypted to our own key, which is the chat's key.
    public static func turnOnOwnChat(_ entry: inout LumigramPeerKey, ownFingerprint: String, ownPublicKey: String) {
        entry.key = LumigramPeerKey.Key(fingerprint: ownFingerprint, publicKey: ownPublicKey, messageId: nil)
        entry.pending = nil
        entry.verified = true
        self.turnOn(&entry, ownFingerprint: ownFingerprint)
    }

    /// The user agreed to encrypt this chat, and our key goes out to it. `strict`: the default for new chats.
    public static func turnOn(_ entry: inout LumigramPeerKey, ownFingerprint: String, strict: Bool) {
        if !entry.enabled {
            entry.strict = strict
        }
        self.turnOn(&entry, ownFingerprint: ownFingerprint)
    }

    public static func turnOn(_ entry: inout LumigramPeerKey, ownFingerprint: String) {
        entry.enabled = true
        entry.lost = false
        entry.sendUnencrypted = false
        entry.sentOwnKey = ownFingerprint
    }
}

// MARK: Own keys

/// One stored copy of an own secret key.
public struct LumigramStoredKey: Equatable {
    public var fingerprint: String?
    public var secretKey: String
    public var synchronizable: Bool
    /// When it was stored on the first device; the newest one is the key in use.
    public var added: Double

    public init(fingerprint: String?, secretKey: String, synchronizable: Bool, added: Double) {
        self.fingerprint = fingerprint
        self.secretKey = secretKey
        self.synchronizable = synchronizable
        self.added = added
    }
}

/// Where own keys are kept: the Keychain in the app, memory in tests.
public protocol LumigramKeyBackend {
    /// Every stored key of the account; nil when they can't be read now (before the first unlock).
    func keys(account: Int64) -> [LumigramStoredKey]?
    func add(_ key: LumigramStoredKey, account: Int64) -> Bool
    /// Marks an existing key as stored now, so it becomes the one in use again.
    func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool
    /// Replaces an existing key's secret with a newer copy of the same key (same fingerprint), keeping its place.
    func replace(_ key: LumigramStoredKey, secretKey: String, account: Int64) -> Bool
    func delete(_ key: LumigramStoredKey, account: Int64) -> Bool
}

/// Own keys per account, several at a time: the newest encrypts and signs, all of them decrypt. Nothing is ever
/// deleted before its replacement is stored, and a new key never overwrites another.
public struct LumigramOwnKeys {
    public let backend: LumigramKeyBackend
    /// The fingerprint of a secret key, nil if it isn't one.
    public let fingerprint: (String) -> String?
    public let now: () -> Double

    public init(backend: LumigramKeyBackend, fingerprint: @escaping (String) -> String?, now: @escaping () -> Double) {
        self.backend = backend
        self.fingerprint = fingerprint
        self.now = now
    }

    /// The account's keys, the one in use first; nil when they can't be read now. Keys stored by the first
    /// version (one item per account, no fingerprint) are moved to the current form.
    public func load(account: Int64) -> [LumigramStoredKey]? {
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
    public func save(secretKey: String, fingerprint: String, account: Int64, synchronizable: Bool) -> Bool {
        let key = LumigramStoredKey(fingerprint: fingerprint, secretKey: secretKey, synchronizable: synchronizable, added: self.now())
        if let existing = self.backend.keys(account: account)?.first(where: { $0.fingerprint == fingerprint }) {
            return self.backend.touch(existing, account: account, added: key.added)
        }
        return self.backend.add(key, account: account)
    }

    /// Replaces keys with newer copies of themselves (`upgraded` returns one, or nil to keep the key): the same
    /// fingerprint, so the order and which key is in use stay. Returns whether any changed.
    public func upgrade(account: Int64, _ upgraded: (String) -> String?) -> Bool {
        var changed = false
        for key in self.load(account: account) ?? [] {
            guard let fingerprint = key.fingerprint, let newer = upgraded(key.secretKey), newer != key.secretKey, self.fingerprint(newer) == fingerprint else {
                continue
            }
            if self.backend.replace(key, secretKey: newer, account: account) {
                changed = true
            }
        }
        return changed
    }

    /// Moves every key to the sync setting: the new copy is stored first, the old one deleted only after that.
    public func applySync(_ synchronizable: Bool, account: Int64) -> Bool {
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

    public func removeAll(account: Int64) {
        for key in self.backend.keys(account: account) ?? [] {
            let _ = self.backend.delete(key, account: account)
        }
    }
}
