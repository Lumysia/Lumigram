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

    /// A message the chat shows as something else (`lumigramShownText`): an encrypted, signed or key message, or an
    /// emoji verification step.
    public static func isShownInPlace(_ text: String) -> Bool {
        return self.isMessage(text) || self.isKeyMessage(text) || self.isClearsigned(text) || text.hasPrefix(self.verificationMarker + "\n")
    }

    /// Marks before a decrypted message's time: its signature is the partner's (or ours), or it isn't. The date node
    /// draws them as symbols (EncryptionMarkGlyph.swift).
    public static let lockMark = "🔒"
    public static let warningMark = "⚠️"
    /// The name of every encrypted photo, video or file on Telegram's servers: nothing about what it holds.
    public static let mediaFileName = "encrypted.pgp"
    /// A cleartext-signed message whose signature is the author's.
    public static let signedMark = "✍️"
    /// The first line of an emoji verification message (LumigramUI's `LumigramSAS`).
    public static let verificationMarker = "🔐 Lumigram verification"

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
        /// When it was sent, as the server says; orders key messages when an id can't.
        public let timestamp: Int32?
        /// Whose signature it should carry.
        public let origin: Origin

        public init(text: String, account: Int64, chat: Int64, author: Int64?, incoming: Bool, trustedSender: Bool, stableId: UInt32, id: Int32, timestamp: Int32? = nil, origin: Origin = .author) {
            self.text = text
            self.account = account
            self.chat = chat
            self.author = author
            self.incoming = incoming
            self.trustedSender = trustedSender
            self.stableId = stableId
            self.id = id
            self.timestamp = timestamp
            self.origin = origin
        }
    }

    public enum Origin: Hashable {
        /// Written by its author in this chat.
        case author
        /// Forwarded from someone, nil when the forward hides who.
        case forwarded(from: Int64?)
    }

    public enum ChatState {
        case off
        case on
        /// A key waits for the user (strict mode); nothing is sent encrypted until they trust it.
        case paused
        /// The chat is encrypted but can't be right now (the own key is missing or expired, or the keys couldn't be
        /// read); nothing is sent until that is fixed.
        case unavailable
        /// An encrypted group where nobody has shared a key yet; nothing is sent until someone does.
        case missingKeys
    }

    /// Set by LumigramUI: what to show for an encrypted message or key message, nil to show the text as it is.
    public static var show: ((Message) -> Shown?)?
    /// Set by LumigramUI: the encryption state of a chat, by account and chat peer id.
    public static var chatState: ((_ account: Int64, _ chat: Int64) -> ChatState)?
    /// Set by LumigramUI: copies selected decrypted text to this device only, for a short time.
    public static var copyLocally: ((String) -> Void)?
    /// Set by LumigramUI: the mark of a message whose media was decrypted (its text is then a plain caption).
    public static var decryptedMediaMark: ((Message) -> String?)?
    /// Set by LumigramUI: our items for the send button's menu in a chat.
    public static var sendMenu: ((_ account: Int64, _ chat: Int64) -> [LumigramSendMenuItem])?
    /// Set by LumigramUI: messages described in a line (Telegram's, typed `Any` here) as the chat shows them, from
    /// what is decrypted already; they are drawn again once the rest is.
    public static var preview: ((_ messages: [Any], _ context: AnyObject) -> [Any])?
    /// Set by LumigramUI: a message listed as a file (Telegram's, typed `Any` here) as the chat shows it.
    public static var listed: ((_ message: Any, _ context: AnyObject) -> Any)?
    /// Set by LumigramUI: sent files that can be offered to send again.
    public static var resendable: ((_ messages: [Any]) -> [Any])?

}

/// Whether a message is shown decrypted: an OpenPGP message, or a file shown as its decrypted text or media with
/// its decrypted caption. Quote, translate, share, edit and copy treat it as private.
public func lumigramIsDecrypted(_ text: String, account: Int64, chat: Int64, id: Int32) -> Bool {
    if LumigramEncryption.isMessage(text) {
        return true
    }
    let message = LumigramEncryption.Message(text: text, account: account, chat: chat, author: nil, incoming: true, trustedSender: false, stableId: 0, id: id)
    return LumigramEncryption.decryptedMediaMark?(message) != nil
}

/// An item of the send button's long-press menu: Send Without Encryption or Send Encrypted.
public struct LumigramSendMenuItem {
    public let title: String
    /// An SF Symbol.
    public let symbol: String
    /// Runs the item; `send` sends what is in the message field (or the attachment) as the menu's Send would.
    public let run: (_ send: @escaping () -> Void) -> Void

    public init(title: String, symbol: String, run: @escaping (_ send: @escaping () -> Void) -> Void) {
        self.title = title
        self.symbol = symbol
        self.run = run
    }
}

/// Our items for the send button's long-press menu in a chat.
public func lumigramSendMenuItems(account: Int64, chat: Int64?) -> [LumigramSendMenuItem] {
    guard let chat else {
        return []
    }
    return LumigramEncryption.sendMenu?(account, chat) ?? []
}

/// The text a message bubble shows in place of an encrypted, signed or key message.
public func lumigramShownText(_ message: LumigramEncryption.Message) -> String? {
    guard LumigramEncryption.isShownInPlace(message.text) else {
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

/// Whether text typed in a chat may only leave it encrypted (features that would send the draft elsewhere, such as
/// AI Compose, are off there).
public func lumigramChatEncrypts(account: Int64?, chat: Int64?) -> Bool {
    guard let account, let chat, let state = LumigramEncryption.chatState?(account, chat) else {
        return false
    }
    return state != .off
}

/// Messages Telegram describes in a line (a chat list row, the reply, forward and edit panels, the pinned message, a
/// reply header) as the chat shows them (`LumigramEncryption.preview`): decrypted text with its formatting and
/// decrypted media, which Telegram then describes as it does any message. Never decrypts on the caller's thread.
public func lumigramPreviewMessages<T>(_ messages: [T], context: AnyObject) -> [T] {
    return LumigramEncryption.preview?(messages, context) as? [T] ?? messages
}

/// A message in a list of files (a chat's shared files, search results, downloads) as the chat shows it: an encrypted
/// file decrypted on this device as its photo, file or voice message, one that isn't (yet) as "Encrypted file".
public func lumigramListedMessage<T>(_ message: T, context: AnyObject) -> T {
    return LumigramEncryption.listed?(message, context) as? T ?? message
}

/// Files sent before that the attachment menu offers to send again: not encrypted files, which only the chat they
/// went to can read.
public func lumigramResendable<T>(_ messages: [T]) -> [T] {
    return LumigramEncryption.resendable?(messages) as? [T] ?? messages
}

/// The chat list's preview: in a chat with hidden previews "New message" while it is unread and nothing after (the
/// row then has no messages to draw, `lumigramHidesPreview`); otherwise what can't be shown decrypted (yet) named in
/// plain words. A row standing for one message (a search result) shows it as it is.
public func lumigramChatListPreview(_ text: String, languageCode: String, account: Int64, chat: Int64, unread: Bool, isMessageRow: Bool) -> String {
    return LumigramImplementation.chatListPreview(text, languageCode, account, chat, unread, isMessageRow)
}

/// The share extension can't encrypt (LumigramUI's encryption doesn't run there), so before the share sheet sends to
/// chats that encrypt it asks; Send Without Encryption lets that one share through, else nothing is sent.
public struct LumigramShareConfirmation {
    public let text: String
    public let sendWithoutEncrypting: String
    public let confirm: () -> Void

    public init(text: String, sendWithoutEncrypting: String, confirm: @escaping () -> Void) {
        self.text = text
        self.sendWithoutEncrypting = sendWithoutEncrypting
        self.confirm = confirm
    }

    public static func needed(peerIds: [Int64], account: Int64, languageCode: String) -> LumigramShareConfirmation? {
        return LumigramImplementation.shareConfirmation(peerIds, account, languageCode)
    }
}
