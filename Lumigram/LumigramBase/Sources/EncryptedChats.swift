import Foundation

/// What an OpenPGP text looks like, for code that can't depend on LumigramCore.
public enum LumigramArmor {
    public static let messageHeader = "-----BEGIN PGP MESSAGE-----"
    public static let keyHeader = "-----BEGIN PGP PUBLIC KEY BLOCK-----"
    public static let keyFooter = "-----END PGP PUBLIC KEY BLOCK-----"

    public static let messageFooter = "-----END PGP MESSAGE-----"
    public static let signedHeader = "-----BEGIN PGP SIGNED MESSAGE-----"
    public static let signatureFooter = "-----END PGP SIGNATURE-----"

    /// Exactly one armored block from `header` to `footer`, nothing around it.
    private static func isBlock(_ text: String, header: String, footer: String) -> Bool {
        guard text.utf8.count < 70_000 else {
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix(header) && trimmed.hasSuffix(footer) && trimmed.components(separatedBy: header).count == 2
    }

    /// An OpenPGP message and nothing else: what an encrypted message looks like to Telegram and to other apps.
    public static func isMessage(_ text: String) -> Bool {
        return self.isBlock(text, header: self.messageHeader, footer: self.messageFooter)
    }

    /// A public key block and nothing else.
    public static func isKeyBlock(_ text: String) -> Bool {
        return self.isBlock(text, header: self.keyHeader, footer: self.keyFooter)
    }

    /// Our key message: a line or two starting with 🔑 (the intro and the fingerprint), then one key block, nothing
    /// after it. Only this form brings a chat partner's key; a key pasted by hand is just offered.
    public static func isMarkedKeyMessage(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("🔑"), let start = trimmed.range(of: self.keyHeader) else {
            return false
        }
        let intro = trimmed[trimmed.startIndex ..< start.lowerBound]
        return intro.count <= 400 && self.isKeyBlock(String(trimmed[start.lowerBound...]))
    }

    /// A cleartext-signed message: readable text with a signature under it.
    public static func isClearsigned(_ text: String) -> Bool {
        return self.isBlock(text, header: self.signedHeader, footer: self.signatureFooter)
    }

    /// A message carrying a public key block (a key message, or a key pasted by hand).
    public static func isKeyMessage(_ text: String) -> Bool {
        return text.utf8.count < 70_000 && text.contains(self.keyHeader) && text.contains(self.keyFooter)
    }

    /// A file that is OpenPGP already (ours, or one made with GnuPG and the like): it goes as it is, never wrapped
    /// again.
    public static func isFile(name: String?, mimeType: String) -> Bool {
        let ext = ((name ?? "") as NSString).pathExtension.lowercased()
        return ["pgp", "gpg", "asc"].contains(ext) || mimeType == "application/pgp-encrypted"
    }

    /// The file Lumigram makes for encrypted media and long texts; the guard lets only this through as it is.
    public static func isLumigramFile(name: String?, mimeType: String) -> Bool {
        return name == "encrypted.pgp" && mimeType == "application/pgp-encrypted"
    }

    /// Whether a file's first bytes are an encrypted OpenPGP message (armored, or a session key or encrypted data
    /// packet), not merely a file named like one: an `.asc` can be readable text, a signature or AsciiDoc.
    public static func isEncryptedContainer(_ head: Data) -> Bool {
        if let text = String(data: head.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), text.hasPrefix("-----BEGIN PGP MESSAGE-----") {
            return true
        }
        guard let first = head.first, first & 0x80 != 0 else {
            return false
        }
        let tag = first & 0x40 != 0 ? first & 0x3F : (first >> 2) & 0x0F
        return [1, 3, 18, 20].contains(tag)
    }
}

/// Chats where text may leave only encrypted: encryption is on there, paused, or can't run right now. LumigramUI
/// publishes the set per account; TelegramCore reads it to keep drafts on this device and to hand every other way of
/// sending there (captions, photos and files, the share sheet, forward comments) to LumigramUI, which encrypts it.
/// Where LumigramUI doesn't run (Siri, the share extension) such sends are refused; the share sheet asks first.
public enum LumigramEncryptedChats {
    private static let key = LumigramDefaults.key("encryptedChats")
    private static let lock = NSLock()

    /// One message on its way out, as TelegramCore sees it.
    public struct Outgoing: Equatable {
        public let text: String
        public let hasMedia: Bool
        public let fileName: String?
        public let mimeType: String?
        public let isOpenPGPFile: Bool
        /// Content besides text and media that the guard can't see into: a formatted ("rich") message, an inline
        /// bot's result (the server posts it), or a message sent as someone else.
        public let hasOtherContent: Bool

        public init(text: String, hasMedia: Bool, fileName: String?, mimeType: String?, hasOtherContent: Bool = false) {
            self.text = text
            self.hasMedia = hasMedia
            self.fileName = fileName
            self.mimeType = mimeType
            self.isOpenPGPFile = mimeType.map { LumigramArmor.isLumigramFile(name: fileName, mimeType: $0) } ?? false
            self.hasOtherContent = hasOtherContent
        }

        /// Whether it may leave an encrypted chat as it is: OpenPGP text, a key, or an OpenPGP file without a caption.
        /// Anything else, including what the guard doesn't know, is held back.
        public var isEncrypted: Bool {
            if self.hasOtherContent {
                return false
            }
            let textIsPlain = !self.text.isEmpty && !LumigramArmor.isMessage(self.text) && !LumigramArmor.isKeyBlock(self.text) && !LumigramArmor.isMarkedKeyMessage(self.text)
            if self.hasMedia {
                return self.isOpenPGPFile && !textIsPlain
            }
            return !textIsPlain
        }
    }

    /// Set by LumigramUI: encrypts messages held back on their way into an encrypted chat (TelegramCore's
    /// `EnqueueMessage` values) and sends them encrypted, or says why it can't. `oneOff`: the chat doesn't encrypt,
    /// the user chose Send Encrypted for these.
    public static var encrypt: ((_ account: Int64, _ peerId: Int64, _ messages: [Any], _ oneOff: Bool) -> Void)?

    /// Until when each Send Without Encryption choice holds.
    private static var plainOnce: [String: Date] = [:]
    private static var encryptOnce: [String: Date] = [:]

    /// What LumigramUI already decided for exact messages: `pass` goes out as it is (encrypted already, an OpenPGP
    /// file sent unchanged, or plain by the user's choice for that send), `encryptOnce` is handed over to be
    /// encrypted as a Send Encrypted choice. Each is used once, by the message it was made for.
    public enum Decision {
        case pass
        case encryptOnce
    }

    private struct Decided {
        let item: Outgoing
        let decision: Decision
        let at: Date
    }

    private static var decided: [String: [Decided]] = [:]
    /// A decided message that never reached the guard (its send failed first) is forgotten after this.
    public static let decidedLifetime: TimeInterval = 60

    /// Whether a message sent as `sendAs` is sent as someone other than the account (a channel or the group).
    public static func sendsAsSomeoneElse(sendAs: Int64?, account: Int64) -> Bool {
        return sendAs.map { $0 != account } ?? false
    }

    /// LumigramUI decided these messages (see `Decision`); the guard then lets them through once, or hands them over
    /// as a Send Encrypted choice, and never back again. Messages encrypted already need nothing.
    public static func decide(_ items: [Outgoing], _ decision: Decision, account: Int64, peerId: Int64) {
        let now = self.now()
        let added = items.filter { !$0.isEncrypted }.map { Decided(item: $0, decision: decision, at: now) }
        guard !added.isEmpty else {
            return
        }
        self.lock.lock()
        defer { self.lock.unlock() }
        let key = "\(account):\(peerId)"
        self.decided[key] = (self.decided[key] ?? []).filter { now.timeIntervalSince($0.at) < self.decidedLifetime } + added
    }

    /// The decision covering every one of `items` (all the same), used up; nil when any isn't covered.
    private static func takeDecision(_ items: [Outgoing], account: Int64, peerId: Int64) -> Decision? {
        let now = self.now()
        self.lock.lock()
        defer { self.lock.unlock() }
        let key = "\(account):\(peerId)"
        var remaining = (self.decided[key] ?? []).filter { now.timeIntervalSince($0.at) < self.decidedLifetime }
        var decision: Decision?
        for item in items {
            guard let index = remaining.firstIndex(where: { $0.item == item && (decision == nil || $0.decision == decision) }) else {
                return nil
            }
            decision = remaining[index].decision
            remaining.remove(at: index)
        }
        self.decided[key] = remaining.isEmpty ? nil : remaining
        return decision
    }

    /// Whether a draft for this chat stays local. TelegramCore syncs drafts without knowing the account, so a chat
    /// counts when any account encrypts with that peer.
    public static func contains(_ peerId: Int64) -> Bool {
        guard let accounts = LumigramDefaults.store.dictionary(forKey: self.key) else {
            return false
        }
        let peer = NSNumber(value: peerId)
        return accounts.values.contains { ($0 as? [NSNumber])?.contains(peer) ?? false }
    }

    public static func peers(account: Int64) -> Set<Int64> {
        let accounts = LumigramDefaults.store.dictionary(forKey: self.key) ?? [:]
        return Set(((accounts["\(account)"] as? [NSNumber]) ?? []).map(\.int64Value))
    }

    /// Whether messages may go to the chat as they are. Outside an encrypted chat everything may; inside one only
    /// what is encrypted already, or what the user just chose to send without encrypting. The rest goes to `encrypt`
    /// with `messages` (nothing is sent where nobody registered it).
    public static func allowsOutgoing(_ items: [Outgoing], account: Int64, peerId: Int64, messages: [Any] = []) -> Bool {
        let held = items.filter { !$0.isEncrypted }
        guard !held.isEmpty else {
            return true
        }
        switch self.takeDecision(held, account: account, peerId: peerId) {
        case .pass?:
            return true
        case .encryptOnce?:
            if let encrypt = self.encrypt, !messages.isEmpty {
                encrypt(account, peerId, messages, true)
            }
            return false
        case nil:
            break
        }
        let oneOff: Bool
        if self.peers(account: account).contains(peerId) {
            if self.takePlainOnce(account: account, peerId: peerId) {
                return true
            }
            oneOff = false
        } else if self.takeEncryptOnce(account: account, peerId: peerId) {
            oneOff = true
        } else {
            return true
        }
        if let encrypt = self.encrypt, !messages.isEmpty {
            encrypt(account, peerId, messages, oneOff)
        }
        return false
    }

    /// Whether an edit may go to the chat: in an encrypted chat only OpenPGP text with the media kept (an edit
    /// would otherwise put typed or decrypted text, or a new unencrypted file, on the server). Fails closed.
    public static func allowsEdit(text: String, mediaChanged: Bool, account: Int64, peerId: Int64) -> Bool {
        guard self.peers(account: account).contains(peerId) else {
            return true
        }
        return !mediaChanged && LumigramArmor.isMessage(text)
    }

    /// The clock the one-off choices are timed with (tests set it).
    public static var now: () -> Date = Date.init
    /// A one-off choice (Send Encrypted, Send Without Encryption) belongs to the send it was made for. Text from the
    /// message field is decided right away (`decide`); media prepared after the tap (photos from iCloud) takes the
    /// choice when it reaches the guard, which uses it up. Another text send clears a plain choice, and a choice
    /// whose send never came is dropped after this: Send Encrypted outlives a slow send (encrypting too much is
    /// harmless), Send Without Encryption doesn't.
    public static let encryptOnceLifetime: TimeInterval = 10 * 60
    public static let plainOnceLifetime: TimeInterval = 60
    /// The share sheet prepares (converts) everything before it sends, which can take minutes for a long video.
    public static let shareLifetime: TimeInterval = 10 * 60

    /// The confirmed plain send went out or didn't happen: the choice can't apply to a later message.
    public static func clearPlainOnce(account: Int64, peerId: Int64) {
        self.lock.lock()
        self.plainOnce["\(account):\(peerId)"] = nil
        self.lock.unlock()
    }

    /// Uses up the Send Without Encryption choice; true if there was one.
    public static func takePlainOnceChoice(account: Int64, peerId: Int64) -> Bool {
        return self.takePlainOnce(account: account, peerId: peerId)
    }

    /// The user chose Send Encrypted for the next message to this chat, which doesn't encrypt otherwise.
    public static func allowEncryptOnce(account: Int64, peerId: Int64) {
        self.lock.lock()
        self.encryptOnce["\(account):\(peerId)"] = self.now()
        self.lock.unlock()
    }

    public static func hasEncryptOnce(account: Int64, peerId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.encryptOnce["\(account):\(peerId)"].map { self.now().timeIntervalSince($0) < self.encryptOnceLifetime } ?? false
    }

    /// Uses up the Send Encrypted choice; true if there was one.
    public static func takeEncryptOnce(account: Int64, peerId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.encryptOnce.removeValue(forKey: "\(account):\(peerId)").map { self.now().timeIntervalSince($0) < self.encryptOnceLifetime } ?? false
    }

    /// The user confirmed sending the next message to this chat without encrypting it.
    public static func allowPlainOnce(account: Int64, peerId: Int64, lifetime: TimeInterval = plainOnceLifetime) {
        self.lock.lock()
        self.plainOnce["\(account):\(peerId)"] = self.now().addingTimeInterval(lifetime)
        self.lock.unlock()
    }

    /// Whether the next message may go without encrypting; it stays allowed for a few seconds, for that one send.
    public static func hasPlainOnce(account: Int64, peerId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.plainOnce["\(account):\(peerId)"].map { self.now() < $0 } ?? false
    }

    private static func takePlainOnce(account: Int64, peerId: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        let allowed = self.plainOnce.removeValue(forKey: "\(account):\(peerId)").map { self.now() < $0 } ?? false
        return allowed
    }

    /// Reset Encryption: no chat of any account encrypts any more.
    public static func removeAll() {
        self.lock.lock()
        defer { self.lock.unlock() }
        LumigramDefaults.store.removeObject(forKey: self.key)
    }

    public static func set(_ peerIds: Set<Int64>, account: Int64) {
        self.lock.lock()
        defer { self.lock.unlock() }
        var accounts = LumigramDefaults.store.dictionary(forKey: self.key) ?? [:]
        accounts["\(account)"] = peerIds.isEmpty ? nil : peerIds.sorted().map { NSNumber(value: $0) }
        LumigramDefaults.store.set(accounts, forKey: self.key)
    }
}
