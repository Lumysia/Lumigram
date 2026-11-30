import Foundation

/// What an OpenPGP text looks like, for code that can't depend on LumigramCore.
public enum LumigramArmor {
    public static let messageHeader = "-----BEGIN PGP MESSAGE-----"
    public static let keyHeader = "-----BEGIN PGP PUBLIC KEY BLOCK-----"
    public static let keyFooter = "-----END PGP PUBLIC KEY BLOCK-----"

    /// An OpenPGP message: what an encrypted message looks like to Telegram and to other apps.
    public static func isMessage(_ text: String) -> Bool {
        return text.utf8.count < 70_000 && text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(self.messageHeader)
    }

    /// A message carrying a public key block (a key message, or a key pasted by hand).
    public static func isKeyMessage(_ text: String) -> Bool {
        return text.utf8.count < 70_000 && text.contains(self.keyHeader) && text.contains(self.keyFooter)
    }
}

/// Chats where text may leave only encrypted: encryption is on there, paused, or can't run right now. LumigramUI
/// publishes the set per account; TelegramCore reads it to keep drafts on this device and to refuse any other way
/// of sending text there (captions, the share sheet, Siri), since only the message field encrypts.
public enum LumigramEncryptedChats {
    private static let key = LumigramDefaults.key("localDraftPeers")
    private static let lock = NSLock()

    public enum Refusal {
        /// Text that isn't an OpenPGP message (a caption, a comment, a reply typed elsewhere): never sent.
        case text
        /// Photos, files, voice messages and the like: sent only if the user agrees, through `resend`.
        case media
    }

    /// Told when a send was held back, with the account, the chat, why, and (for media) how to send it after all.
    public static var refused: ((_ account: Int64, _ peerId: Int64, _ refusal: Refusal, _ resend: (() -> Void)?) -> Void)?

    private static var agreed: Set<String> = []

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

    /// Whether messages may go to the chat as they are, given each one's text and whether it carries media. Outside
    /// an encrypted chat everything may; inside one, text only as an OpenPGP message or key message, and media only
    /// once the user agreed (`resend` sends it then; without one, as in extensions, media is refused too).
    public static func allowsOutgoing(_ messages: [(text: String, hasMedia: Bool)], account: Int64, peerId: Int64, resend: (() -> Void)? = nil) -> Bool {
        let plainText = messages.contains { !$0.text.isEmpty && !LumigramArmor.isMessage($0.text) && !LumigramArmor.isKeyMessage($0.text) }
        let media = messages.contains { $0.hasMedia }
        guard plainText || media, self.peers(account: account).contains(peerId) else {
            return true
        }
        if plainText {
            self.refused?(account, peerId, .text, nil)
            return false
        }
        let token = "\(account):\(peerId)"
        self.lock.lock()
        let wasAgreed = self.agreed.remove(token) != nil
        self.lock.unlock()
        if wasAgreed {
            return true
        }
        self.refused?(account, peerId, .media, resend.map { resend in
            return {
                self.lock.lock()
                self.agreed.insert(token)
                self.lock.unlock()
                resend()
            }
        })
        return false
    }

    public static func set(_ peerIds: Set<Int64>, account: Int64) {
        self.lock.lock()
        defer { self.lock.unlock() }
        var accounts = LumigramDefaults.store.dictionary(forKey: self.key) ?? [:]
        accounts["\(account)"] = peerIds.isEmpty ? nil : peerIds.sorted().map { NSNumber(value: $0) }
        LumigramDefaults.store.set(accounts, forKey: self.key)
    }

    /// No chat is encrypted while the feature is off.
    public static func clearAll() {
        self.lock.lock()
        defer { self.lock.unlock() }
        LumigramDefaults.store.removeObject(forKey: self.key)
    }
}
