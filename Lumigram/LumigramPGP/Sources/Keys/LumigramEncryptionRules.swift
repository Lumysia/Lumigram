import Foundation
import LumigramBase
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
        /// Which message id space that id is from (`LumigramEncryptionRules.idSpace`): ids from different spaces
        /// don't say which message came first.
        public var space: Int64?
        /// The message's date, never later than when it arrived here: a later message wins even when the server
        /// gave an earlier one a huge id.
        public var date: Int32?

        public init(fingerprint: String, publicKey: String, messageId: Int32?, space: Int64? = nil, date: Int32? = nil) {
            self.fingerprint = fingerprint
            self.publicKey = publicKey
            self.messageId = messageId
            self.space = space
            self.date = date
        }
    }

    /// Their key, trusted on first sight; it encrypts only while the user has encryption on here (`enabled`).
    public var key: Key?
    /// A different, newer key waiting for the user (strict mode); otherwise a new key takes over at once, like in
    /// Signal, and the chat says so.
    public var pending: Key?
    /// The key a change replaced without asking, so Keep Previous Key can go back to it.
    public var replaced: Key?
    /// Keys this partner used before: a key message with one of them is history, not a change, and their older
    /// messages still show as signed by them.
    public var retiredKeys: [Key] = []
    /// Keys the user kept out or forgot: never trusted on sight again, at most offered as `pending`.
    public var rejected: [String] = []
    /// The safety code was compared with theirs.
    public var verified = false
    /// The user tapped Trust on this key. One person has one entry, so trust given in any chat counts in all.
    public var trusted = false
    /// Strict mode for this chat: only trusted keys (Trust, or verified) are encrypted to, and a changed key waits.
    public var strict = false
    /// Which of our keys was last sent to this chat (its fingerprint, "+pq" with the post-quantum subkey), whether
    /// or not the chat encrypts now.
    public var sentOwnKey: String?
    /// Encryption is on here: the user closed the lock, or invited them to encrypt.
    public var enabled = false
    /// This chat was encrypted but its keys couldn't be read back; nothing is sent until the user sets it up again.
    public var lost = false
    /// A group, encrypted to every member's key (members' keys live in their own entries).
    public var isGroup = false
    /// A group's readers at its last encrypted send, and the members left out then: the next send says who changed,
    /// also after the app was closed in between.
    public var readers: [Int64]?
    public var leftOut: [Int64]?
    /// The key in use took over from this one (its fingerprint) without a note, vouched for by it: a quiet trace for
    /// Encryption Info. Cleared when the key changes any other way.
    public var vouchedFrom: String?
    /// What this device itself decided, for syncing with the user's other devices (`LumigramEncryptionSync`).
    public var sync: LumigramPeerSync?

    public init() {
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
    /// Their key, the one this chat encrypts with while encryption is on.
    case current(verified: Bool)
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
            return !entry.enabled || entry.lost ? .sendKey : nil
        case .missing?:
            return .createKey(mayBeSyncing: keySync)
        case .expired?, .unusable?, nil:
            return nil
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
        guard entry.enabled, entry.key != nil else {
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
            return entry.lost || entry.enabled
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
    /// and the group's Privacy screen and Encryption Info say who); someone joining never stops it. Nobody to
    /// encrypt to stops it. `members` are the other members' entries, nil while the member list isn't known.
    public static func groupState(_ group: LumigramPeerKey, members: [LumigramPeerKey]?, own: LumigramOwnKeyCondition) -> LumigramEncryption.ChatState {
        if group.lost {
            return .unavailable
        }
        guard group.enabled else {
            return .off
        }
        guard let members, members.count <= self.maxGroupMembers, own == .usable else {
            return .unavailable
        }
        return members.contains(where: { self.receivesGroupMessages($0, group: group) }) ? .on : .missingKeys
    }

    /// Who started reading a group, or can't any more, since its last encrypted send, remembered in the group's
    /// entry. On the first send the readers are told (who can't read is on the group's Privacy screen).
    public static func readerChanges(_ group: inout LumigramPeerKey, reading: Set<Int64>, leftOut: Set<Int64>) -> (sharedKey: [Int64], cantRead: [Int64]) {
        let previousReaders = group.readers.map(Set.init)
        let previousLeftOut = Set(group.leftOut ?? [])
        group.readers = reading.sorted()
        group.leftOut = leftOut.sorted()
        let sharedKey = reading.subtracting(previousReaders ?? [])
        let cantRead = previousReaders == nil ? [] : leftOut.subtracting(previousLeftOut)
        return (sharedKey.sorted(), cantRead.sorted())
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
    /// `merge`: two copies of the same key as one (`LumigramPGP.mergePublic`); without it a stored copy is never
    /// replaced, since a copy may lack parts the stored one has (the post-quantum subkey, a revocation).
    /// `space`: the message id space the key message is from (`idSpace`); ids are compared only inside one.
    /// `date`: the message's date; one later than `now()` counts as now.
    public static func receiveKey(_ entry: inout LumigramPeerKey, fingerprint: String, publicKey: String, messageId: Int32, space: Int64 = 0, date: Int32? = nil, vouchedByCurrent: Bool = false, autoAccept: Bool = false, merge: ((_ stored: String, _ incoming: String) -> String?)? = nil) -> LumigramKeyBubble {
        let date = date.map { min($0, self.now()) }
        let incoming = LumigramPeerKey.Key(fingerprint: fingerprint, publicKey: publicKey, messageId: messageId, space: space == 0 ? nil : space, date: date)
        // Within one id space a lower id is an older message, unless it was sent later (the server chooses ids, and a
        // forged huge one mustn't make every later key message "earlier"); across spaces nothing is known, so it
        // counts as new.
        let isNewer = { (key: LumigramPeerKey.Key) -> Bool in
            guard let id = key.messageId, (key.space ?? 0) == space else {
                return true
            }
            if messageId > id {
                return true
            }
            if let date, let stored = key.date {
                return date > stored
            }
            return false
        }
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
            // Another copy of the same key (a new expiry date, a new subkey, or one with parts cut out): merged with
            // the stored one, so whatever either has stays, and a revocation or the newest binding wins.
            if current.publicKey != publicKey, let merged = merge?(current.publicKey, publicKey), merged != current.publicKey {
                // The merged copy keeps where the stored one came from, and the newer message of the same id space.
                var key = current
                key.publicKey = merged
                if (current.space ?? 0) == space, isNewer(current) {
                    key.messageId = messageId
                    key.date = date ?? current.date
                }
                entry.key = key
            }
            return self.bubble(entry)
        }
        if entry.retiredKeys.contains(where: { $0.fingerprint == fingerprint }) {
            return .earlier
        }
        if !isNewer(current), current.messageId != messageId {
            return .earlier
        }
        // Their key in use certified this one: the same person moved to a new key (another device of theirs, or a
        // key they imported), which only the holder of the current key can say. It takes over without a warning.
        if vouchedByCurrent, !entry.rejected.contains(fingerprint) {
            self.retire(&entry, current)
            entry.key = incoming
            entry.vouchedFrom = current.fingerprint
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
            entry.vouchedFrom = nil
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

    /// Their current key's message: their key, whether or not this chat encrypts now.
    private static func bubble(_ entry: LumigramPeerKey) -> LumigramKeyBubble {
        return .current(verified: entry.verified)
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

    /// Whether a forwarded message that decrypted carries the lock rather than the warning. Forwarding re-sends it,
    /// so a signature naming the chat it was written in counts too. When the forward names its author and their key
    /// is known, the signature must be theirs; when it hides them, or their key isn't known, there is nothing to check
    /// it against and the lock stands for the encryption alone.
    public static func forwardShowsLock(authorKeyKnown: Bool, signer: LumigramSignerKey?) -> Bool {
        return !authorKeyKnown || signer == .theirs
    }

    /// Whether a change to someone's entry changes how their messages and key messages look (lock marks, key
    /// bubbles), so the chats showing them draw them again. A newer copy of the same key doesn't.
    public static func changesShownMessages(_ before: LumigramPeerKey, _ after: LumigramPeerKey) -> Bool {
        let look = { (entry: LumigramPeerKey) -> [String] in
            return [
                entry.key?.fingerprint ?? "-", entry.pending?.fingerprint ?? "-", entry.replaced?.fingerprint ?? "-",
                entry.retiredKeys.map(\.fingerprint).joined(separator: ","), entry.rejected.joined(separator: ","),
                "\(entry.verified)\(entry.trusted)\(entry.strict)\(entry.enabled)\(entry.lost)",
            ]
        }
        return look(before) != look(after)
    }

    /// How far decrypting a message's encrypted file got.
    public enum Decryption: Equatable {
        case notStarted
        case working
        case failed
        case done(copyKept: Bool)
    }

    /// What our own message shows once it is sent, when it had a file the chat decrypted (or was decrypting) while
    /// it was being sent.
    public enum SentCopy: Equatable {
        /// The copy decrypted while sending becomes the sent message's.
        case takeOver
        /// That decryption is still running, and shows the message again under its new id when it ends.
        case wait
        /// Decrypt the sent file itself, now: the earlier attempt left nothing to show.
        case decrypt
    }

    /// Sending gives our message the server's id and the server's copy of its encrypted file: the same bytes under
    /// another file id, so what was decrypted for the message before (`earlier`) still holds. `nil` when the message
    /// isn't such a sent copy: it was not being sent (`wasBeingSent`, a local id), it still has the id it had then
    /// (`sameId`), its file differs in size, or nothing was decrypted for it.
    public static func sentCopy(wasBeingSent: Bool, sameId: Bool, sizeThen: Int64?, sizeNow: Int64?, earlier: Decryption) -> SentCopy? {
        guard wasBeingSent, !sameId, let sizeThen, let sizeNow, sizeThen == sizeNow else {
            return nil
        }
        switch earlier {
        case .notStarted:
            return nil
        case .working:
            return .wait
        case .failed, .done(copyKept: false):
            return .decrypt
        case .done(copyKept: true):
            return .takeOver
        }
    }

    /// How a message's media opens, from any screen.
    public enum Opening: Equatable {
        /// As it is stored: nothing of Lumigram's to show in its place.
        case asIs
        /// What the chat shows in place of the encrypted file.
        case shown
        /// Decrypted first, then opened as the chat shows it; never as the encrypted file.
        case decryptFirst
    }

    /// `shownDecrypted`: the chat shows decrypted media (or a long text's text file) for the message. Otherwise a file
    /// Lumigram encrypted (`encryptedFile`, by its name on the server or `listedName`, which lists give it until it is
    /// decrypted) in a chat that can encrypt is decrypted first; anyone else's OpenPGP file opens as the file it is,
    /// and Decrypt in its menu stays the user's choice.
    public static func opening(shownDecrypted: Bool, encryptedFile: (name: String?, mimeType: String)?, listedName: String, encryptableChat: Bool) -> Opening {
        if shownDecrypted {
            return .shown
        }
        guard let file = encryptedFile, encryptableChat else {
            return .asIs
        }
        let name = file.name == listedName ? LumigramEncryption.mediaFileName : file.name
        return LumigramArmor.isLumigramFile(name: name, mimeType: file.mimeType) ? .decryptFirst : .asIs
    }

    /// Whether an encrypted file near the screen is decrypted without a tap: only in a chat that encrypts (or for our
    /// own file), once it is on this device, or when it fits the most generous of Telegram's automatic download limits
    /// on for this chat and network (`autoDownloadLimits`: photos, videos, files; what the file holds is hidden, and
    /// its size is seen anyway) and `limit`. Anything else waits for a tap.
    public static func decryptsWithoutTap(chatEncrypts: Bool, ours: Bool, downloaded: Bool, autoDownloadLimits: [Int64], size: Int64?, limit: Int64) -> Bool {
        guard chatEncrypts || ours else {
            return false
        }
        if downloaded {
            return true
        }
        guard let size, size >= 0, let generous = autoDownloadLimits.max() else {
            return false
        }
        return size <= min(generous, limit)
    }

    /// Turning on sends nothing: our current key went to this chat already, and in a one-to-one chat their key is
    /// known (the chat was on before, or they sent theirs after ours).
    public static func turnsOnWithoutSending(_ entry: LumigramPeerKey, ownVersion: String) -> Bool {
        return (entry.isGroup || entry.key != nil) && entry.pending == nil && entry.sentOwnKey == ownVersion
    }

    /// The chat's lock: Encrypted, Not encrypted, or Waiting for their key (on, but their key hasn't come yet). A
    /// chat whose keys can't be read stays Encrypted, so nothing leaves it in plain text by mistake.
    public static func lock(_ entry: LumigramPeerKey) -> LumigramChatLock {
        if entry.lost {
            return .encrypted
        }
        guard entry.enabled else {
            return .notEncrypted
        }
        return entry.key == nil ? .waiting : .encrypted
    }

    /// A group's lock: Waiting while no other member has a key it can encrypt to. `members` nil: not known yet.
    public static func groupLock(_ group: LumigramPeerKey, members: [LumigramPeerKey]?) -> LumigramChatLock {
        if group.lost {
            return .encrypted
        }
        guard group.enabled else {
            return .notEncrypted
        }
        guard let members else {
            return .encrypted
        }
        return members.contains(where: { self.receivesGroupMessages($0, group: group) }) ? .encrypted : .waiting
    }

    /// The clock key message dates are capped with, in seconds (tests set it).
    public static var now: () -> Int32 = { Int32(clamping: Int64(Date().timeIntervalSince1970)) }

    /// The message id space of a chat: each supergroup and channel counts its own ids; one-to-one chats and basic
    /// groups share the account's (space 0).
    public static func idSpace(chat: Int64, isSupergroup: Bool) -> Int64 {
        return isSupergroup ? chat : 0
    }

    /// The name of a chat in signatures (`chat@lumigram.lumysia.net`), the same on every member's phone: the group's
    /// id, or both people's ids for a one-to-one chat. A message signed for one chat and shown in another is re-sent.
    public static func chatName(account: Int64, chat: Int64, isGroup: Bool) -> String {
        return isGroup ? "group:\(chat)" : "users:\(min(account, chat)):\(max(account, chat))"
    }

    /// Turn Off: only what the user sends stops being encrypted. Their key, its trust and the keys exchanged stay,
    /// so their messages still show as theirs and turning it on again sends nothing.
    public static func turnOff(_ entry: inout LumigramPeerKey) {
        entry.enabled = false
        // Keys that couldn't be read: the user chose plain text here, so it stops waiting to be set up again.
        entry.lost = false
    }

    private static func retire(_ entry: inout LumigramPeerKey, _ old: LumigramPeerKey.Key) {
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
        entry.vouchedFrom = nil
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
        entry.retiredKeys.removeAll { $0.fingerprint == previous.fingerprint }
        entry.key = previous
        entry.vouchedFrom = nil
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
        for fingerprint in ([entry.key, entry.pending].compactMap { $0 } + entry.retiredKeys).map(\.fingerprint) where !rejected.contains(fingerprint) {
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
        entry.sentOwnKey = ownFingerprint
    }
}

// MARK: Own keys

/// One stored copy of an own secret key.
public struct LumigramStoredKey: Equatable {
    public var fingerprint: String
    public var secretKey: String
    public var synchronizable: Bool
    /// When it was stored on the first device; the newest one is the key in use.
    public var added: Double
    /// Made because the one before may have leaked: its key message isn't vouched for by older keys. Kept with the
    /// key, so every device that has the key (iCloud Keychain) decides the same.
    public var unvouched: Bool

    public init(fingerprint: String, secretKey: String, synchronizable: Bool, added: Double, unvouched: Bool = false) {
        self.fingerprint = fingerprint
        self.secretKey = secretKey
        self.synchronizable = synchronizable
        self.added = added
        self.unvouched = unvouched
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

    /// The account's keys, the one in use first; nil when they can't be read now.
    public func load(account: Int64) -> [LumigramStoredKey]? {
        guard let keys = self.backend.keys(account: account) else {
            return nil
        }
        var seen = Set<String>()
        return keys
            .filter { seen.insert($0.fingerprint).inserted }
            .sorted { ($0.added, $0.fingerprint) > ($1.added, $1.fingerprint) }
    }

    /// Stores a key and makes it the one in use; the others stay for decrypting older messages.
    public func save(secretKey: String, fingerprint: String, account: Int64, synchronizable: Bool, unvouched: Bool = false) -> Bool {
        let key = LumigramStoredKey(fingerprint: fingerprint, secretKey: secretKey, synchronizable: synchronizable, added: self.now(), unvouched: unvouched)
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
            guard let newer = upgraded(key.secretKey), newer != key.secretKey, self.fingerprint(newer) == key.fingerprint else {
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
