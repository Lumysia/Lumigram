import Foundation
import LumigramBase

/// What Telegram's modules need to know about encrypted messages, in plain types. The work happens in LumigramUI,
/// which registers the closures below at launch; until then (and in extensions) every helper falls back to text
/// checks only.
public enum LumigramEncryption {
    public static let messageHeader = LumigramArmor.messageHeader
    public static let keyHeader = LumigramArmor.keyHeader
    public static let keyFooter = LumigramArmor.keyFooter

    /// An OpenPGP message: what an encrypted message looks like to Telegram and to other apps.
    public static func isMessage(_ text: String) -> Bool {
        return LumigramArmor.isMessage(text)
    }

    /// A message carrying a public key block (a key message, or a key pasted by hand).
    public static func isKeyMessage(_ text: String) -> Bool {
        return LumigramArmor.isKeyMessage(text)
    }

    /// Our own key message format, the only one that brings a chat partner's key.
    public static func isMarkedKeyMessage(_ text: String) -> Bool {
        return LumigramArmor.isMarkedKeyMessage(text)
    }

    public static func isClearsigned(_ text: String) -> Bool {
        return LumigramArmor.isClearsigned(text)
    }

    /// Marks before a decrypted message's time: its signature is the partner's (or ours), or it isn't. The date node
    /// draws them as symbols (EncryptionMarkGlyph.swift).
    public static let lockMark = "🔒"
    public static let warningMark = "⚠️"
    /// The name of every encrypted photo, video or file on Telegram's servers: nothing about what it holds.
    public static let mediaFileName = "encrypted.pgp"
    /// A cleartext-signed message whose signature is the author's.
    public static let signedMark = "✍️"

    public struct Shown {
        public let text: String
        /// `lockMark` or `warningMark` before the time, nil for key messages.
        public let mark: String?

        public init(text: String, mark: String?) {
            self.text = text
            self.mark = mark
        }
    }

    public struct Message {
        public let text: String
        public let account: Int64
        public let chat: Int64
        public let author: Int64?
        public let incoming: Bool
        /// Sent by the author in their own name (a person or a bot): not forwarded, and not through an inline bot,
        /// whose content someone else wrote. Only such a message can bring the author's key.
        public let trustedSender: Bool
        public let stableId: UInt32
        /// The message's id in the chat; ids grow with time, which orders key messages by when they were sent.
        public let id: Int32

        public init(text: String, account: Int64, chat: Int64, author: Int64?, incoming: Bool, trustedSender: Bool, stableId: UInt32, id: Int32) {
            self.text = text
            self.account = account
            self.chat = chat
            self.author = author
            self.incoming = incoming
            self.trustedSender = trustedSender
            self.stableId = stableId
            self.id = id
        }
    }

    public enum ChatState {
        case off
        case on
        /// The partner's key changed; nothing is sent encrypted until the user accepts the new key.
        case paused
        /// The chat is encrypted but can't be right now (the own key is missing or expired, or the keys couldn't be
        /// read); nothing is sent until that is fixed.
        case unavailable
        /// An encrypted group where someone has no key yet; nothing is sent until they share one.
        case missingKeys
    }

    /// Set by LumigramUI: what to show for an encrypted message or key message, nil to show the text as it is.
    public static var show: ((Message) -> Shown?)?
    /// Set by LumigramUI: the encryption state of a chat, by account and chat peer id.
    public static var chatState: ((_ account: Int64, _ chat: Int64) -> ChatState)?
    /// Set by LumigramUI: copies selected decrypted text to this device only, for a short time.
    public static var copyLocally: ((String) -> Void)?
    /// Set by LumigramUI: asks before sending the next message to a chat unencrypted, then calls `send`.
    public static var confirmUnencryptedSend: ((_ account: Int64, _ chat: Int64, _ send: @escaping () -> Void) -> Void)?
    /// Set by LumigramUI: the mark of a message whose media was decrypted (its text is then a plain caption).
    public static var decryptedMediaMark: ((Message) -> String?)?
}

/// The text a message bubble shows in place of an encrypted, signed or key message.
public func lumigramShownText(_ message: LumigramEncryption.Message) -> String? {
    guard LumigramEncryption.isMessage(message.text) || LumigramEncryption.isKeyMessage(message.text) || LumigramEncryption.isClearsigned(message.text) else {
        return nil
    }
    return LumigramEncryption.show?(message)?.text
}

/// The mark and a space for the time of a decrypted message, nil otherwise.
public func lumigramEncryptionMark(_ message: LumigramEncryption.Message) -> String? {
    guard LumigramEncryption.isMessage(message.text) || LumigramEncryption.isClearsigned(message.text) else {
        return LumigramEncryption.decryptedMediaMark?(message).map { $0 + " " }
    }
    return LumigramEncryption.show?(message)?.mark.map { $0 + " " }
}

/// The message field's placeholder in an encrypted chat.
public func lumigramComposerPlaceholder(_ placeholder: String, account: Int64?, chat: Int64?, languageCode: String) -> String {
    guard let account, let chat, let state = LumigramEncryption.chatState?(account, chat) else {
        return placeholder
    }
    let strings = LumigramEncryptionStrings(languageCode: languageCode)
    switch state {
    case .off:
        return placeholder
    case .on:
        return strings.encryptedMessage
    case .paused:
        return strings.encryptionPaused
    case .unavailable:
        return strings.encryptionUnavailable
    case .missingKeys:
        return strings.membersWithoutKeys
    }
}

/// The chat list's preview of an encrypted message or key message.
public func lumigramChatListPreview(_ text: String, languageCode: String) -> String {
    let strings = LumigramEncryptionStrings(languageCode: languageCode)
    if LumigramEncryption.isMessage(text) || text == LumigramEncryption.mediaFileName {
        return "🔒 " + strings.encryptedMessage
    } else if LumigramEncryption.isKeyMessage(text) {
        return "🔑 " + strings.encryptionKey
    }
    return text
}

/// A notification's text: encrypted messages are never decrypted for notifications, which iOS keeps on disk.
public func lumigramNotificationBody(_ body: String) -> String {
    let languageCode = Locale.preferredLanguages.first ?? "en"
    if body.contains(LumigramEncryption.messageHeader) {
        return "🔒 " + LumigramEncryptionStrings(languageCode: languageCode).encryptedMessage
    } else if LumigramEncryption.isKeyMessage(body) {
        return "🔑 " + LumigramEncryptionStrings(languageCode: languageCode).encryptionKey
    }
    return body
}

/// The few texts shown by Telegram's own modules, which have a language code but no LumigramStrings.
public struct LumigramEncryptionStrings {
    private let isChinese: Bool

    public init(languageCode: String) {
        self.isChinese = languageCode.hasPrefix("zh")
    }

    public var encryptedMessage: String { self.isChinese ? "加密消息" : "Encrypted message" }
    public var encryptionKey: String { self.isChinese ? "加密密钥" : "Encryption key" }
    public var sendWithoutEncrypting: String { self.isChinese ? "不加密发送" : "Send Without Encrypting" }
    public var encryptionPaused: String { self.isChinese ? "加密已暂停：对方的密钥变了" : "Encryption paused: their key changed" }
    public var membersWithoutKeys: String { self.isChinese ? "无法加密：有成员还没有密钥" : "Can't encrypt: someone has no key" }
    public var encryptionUnavailable: String { self.isChinese ? "无法加密：请查看你的密钥" : "Can't encrypt: check your key" }
}
