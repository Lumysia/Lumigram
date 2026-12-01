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
    /// Set by LumigramUI: asks before sending the next message to a chat unencrypted, then calls `send`.
    public static var confirmUnencryptedSend: ((_ account: Int64, _ chat: Int64, _ send: @escaping () -> Void) -> Void)?
    /// Set by LumigramUI: the mark of a message whose media was decrypted (its text is then a plain caption).
    public static var decryptedMediaMark: ((Message) -> String?)?
    /// Set by LumigramUI: the decrypted text of a long message sent as a file, once it was decrypted.
    public static var decryptedFileText: ((_ account: Int64, _ chat: Int64, _ id: Int32) -> String?)?
    /// Set by LumigramUI: our items for the send button's menu in a chat.
    public static var sendMenu: ((_ account: Int64, _ chat: Int64) -> [LumigramSendMenuItem])?
    /// Set by LumigramUI: a chat's lock, nil where chats can't be encrypted.
    public static var lock: ((_ account: Int64, _ chat: Int64) -> LumigramChatLock?)?
    /// Set by LumigramUI: whether someone's key in this chat changed and the user hasn't dealt with it yet (Verify,
    /// Trust or Keep Previous Key); the lock carries a warning while it did.
    public static var keyChanged: ((_ account: Int64, _ chat: Int64) -> Bool)?
    /// Set by LumigramUI: messages described in a line (Telegram's, typed `Any` here) as the chat shows them, from
    /// what is decrypted already; they are drawn again once the rest is.
    public static var preview: ((_ messages: [Any], _ context: AnyObject) -> [Any])?
    /// Set by LumigramUI: a message listed as a file (Telegram's, typed `Any` here) as the chat shows it.
    public static var listed: ((_ message: Any, _ context: AnyObject) -> Any)?
    /// Set by LumigramUI: sent files that can be offered to send again.
    public static var resendable: ((_ messages: [Any]) -> [Any])?

    private static let refreshLock = NSLock()
    private static var refreshes: [Int64: [Int64: () -> Void]] = [:]

    /// Called by LumigramUI after a chat's lock may have changed: the chats showing a lock for the account draw it
    /// again.
    public static func lockChanged(account: Int64) {
        self.refreshLock.lock()
        let refreshes = Array((self.refreshes[account] ?? [:]).values)
        self.refreshLock.unlock()
        for refresh in refreshes {
            refresh()
        }
    }

    fileprivate static func watchLock(account: Int64, chat: Int64, refresh: @escaping () -> Void) {
        self.refreshLock.lock()
        self.refreshes[account, default: [:]][chat] = refresh
        self.refreshLock.unlock()
    }
}

/// A chat's encryption as the user sees it, the same three words everywhere.
public enum LumigramChatLock: Int32 {
    case notEncrypted = 0
    /// On, but their key (or, in a group, anyone's) hasn't come yet.
    case waiting = 1
    case encrypted = 2

    /// Added to the lock's value while a key change waits for the user.
    public static let keyChangedFlag: Int32 = 0x100
}

/// A chat's lock as a `LumigramChatLock` raw value, with `keyChangedFlag` while a key change waits; nil where there
/// is none (channels have none). `refresh` (which should hold the chat weakly) runs when the lock may have changed
/// elsewhere; the latest caller for a chat is the one told.
public func lumigramChatLock(account: Int64, chat: Int64?, isChannel: Bool, refresh: @escaping () -> Void) -> Int32? {
    guard let chat, !isChannel, let lock = LumigramEncryption.lock?(account, chat) else {
        return nil
    }
    LumigramEncryption.watchLock(account: account, chat: chat, refresh: refresh)
    return lock.rawValue | (LumigramEncryption.keyChanged?(account, chat) == true ? LumigramChatLock.keyChangedFlag : 0)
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

/// An encrypted message's text, or a long one's sent as a file, read now: its decrypted text, nil to take the
/// message as Telegram would.
public func lumigramReplyText(_ text: String, account: Int64, chat: Int64, author: Int64?, incoming: Bool, stableId: UInt32, id: Int32, languageCode: String) -> String? {
    let message = LumigramEncryption.Message(text: text, account: account, chat: chat, author: author, incoming: incoming, trustedSender: true, stableId: stableId, id: id)
    if LumigramEncryption.isMessage(text) || LumigramEncryption.isClearsigned(text) {
        return LumigramEncryption.show?(message)?.text
    }
    if LumigramEncryption.isKeyMessage(text) {
        return LumigramEncryptionStrings(languageCode: languageCode).encryptionKey
    }
    return LumigramEncryption.decryptedFileText?(account, chat, id)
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

/// Whether the notification service donates a message to Siri: not with Keep Chats Out of Siri on, which also keeps
/// decrypted notification text out of it.
public func lumigramDonatesToSiri() -> Bool {
    return !LumigramSettings.shared[.keepChatsOutOfSiri]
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
    if !isMessageRow, lumigramHidesPreview(account: account, chat: chat) {
        return unread ? lumigramNewMessageText(languageCode: languageCode) : ""
    }
    return LumigramEncryptionStrings(languageCode: languageCode).named(text) ?? text
}

/// A notification's text when the notification service didn't decrypt it (`lumigramNotificationText`).
public func lumigramNotificationBody(_ body: String) -> String {
    return LumigramEncryptionStrings(languageCode: Locale.preferredLanguages.first ?? "en").named(body) ?? body
}

/// The few texts shown by Telegram's own modules, which have a language code but no LumigramStrings.
public struct LumigramEncryptionStrings {
    private let isChinese: Bool

    public init(languageCode: String) {
        self.isChinese = languageCode.hasPrefix("zh")
    }

    public var encryptedMessage: String { self.isChinese ? "加密消息" : "Encrypted message" }
    public var encryptionKey: String { self.isChinese ? "加密密钥" : "Encryption key" }
    /// An encrypted file not decrypted on this device, where a list shows file names.
    public var encryptedFile: String { self.isChinese ? "加密文件" : "Encrypted file" }

    /// What a preview says for text that is OpenPGP (a message, an encrypted file's name, a key), nil for other text.
    public func named(_ text: String) -> String? {
        if text.contains(LumigramEncryption.messageHeader) || text == LumigramEncryption.mediaFileName {
            return self.encryptedMessage
        } else if LumigramEncryption.isKeyMessage(text) {
            return self.encryptionKey
        }
        return nil
    }
    /// The share sheet can't encrypt: what it says before sending to an encrypted chat.
    public var shareNotEncrypted: String { self.isChinese ? "这个聊天已加密。要加密发送，请在 Lumigram 里发。" : "This chat is encrypted. Open Lumigram to send it encrypted." }
    /// What a decrypted file holds, in Telegram's words, by the kind in its details (`LumigramMediaDetails.Kind`); a
    /// sticker with its emoji.
    public func media(_ kind: String, emoji: String? = nil) -> String {
        switch kind {
        case "photo":
            return self.isChinese ? "图片" : "Photo"
        case "video":
            return self.isChinese ? "视频" : "Video"
        case "round":
            return self.isChinese ? "视频消息" : "Video Message"
        case "gif":
            return "GIF"
        case "voice":
            return self.isChinese ? "语音消息" : "Voice Message"
        case "audio":
            return self.isChinese ? "音频" : "Audio"
        case "sticker":
            return [self.isChinese ? "贴纸" : "Sticker", emoji ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        default:
            return self.isChinese ? "文件" : "File"
        }
    }
    public var sendWithoutEncrypting: String { self.isChinese ? "不加密发送" : "Send Without Encryption" }
    /// The lock's three states, the same words everywhere.
    public var keyChanged: String { self.isChinese ? "对方的密钥变了" : "their key changed" }
    public func lock(_ lock: LumigramChatLock) -> String {
        switch lock {
        case .encrypted:
            return self.isChinese ? "已加密" : "Encrypted"
        case .notEncrypted:
            return self.isChinese ? "未加密" : "Not encrypted"
        case .waiting:
            return self.isChinese ? "等待对方的密钥" : "Waiting for their key"
        }
    }
}

/// The share extension can't encrypt (LumigramUI doesn't run there), so before the share sheet sends to chats that
/// encrypt it asks; Send Without Encryption lets that one share through, else nothing is sent.
public struct LumigramShareConfirmation {
    public let text: String
    public let sendWithoutEncrypting: String
    private let account: Int64
    private let chats: [Int64]

    public static func needed(peerIds: [Int64], account: Int64, languageCode: String) -> LumigramShareConfirmation? {
        let encrypting = LumigramEncryptedChats.peers(account: account)
        let chats = peerIds.filter { encrypting.contains($0) && !LumigramEncryptedChats.hasPlainOnce(account: account, peerId: $0) }
        guard !chats.isEmpty else {
            return nil
        }
        let strings = LumigramEncryptionStrings(languageCode: languageCode)
        return LumigramShareConfirmation(text: strings.shareNotEncrypted, sendWithoutEncrypting: strings.sendWithoutEncrypting, account: account, chats: chats)
    }

    public func confirm() {
        for chat in self.chats {
            LumigramEncryptedChats.allowPlainOnce(account: self.account, peerId: chat, lifetime: LumigramEncryptedChats.shareLifetime)
        }
    }
}
