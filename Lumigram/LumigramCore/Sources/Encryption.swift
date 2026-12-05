import Foundation
import LumigramBase
import LumigramHooks
import LumigramText

extension LumigramEncryption {
    /// Set by LumigramUI: asks before sending the next message to a chat unencrypted, then calls `send`.
    public static var confirmUnencryptedSend: ((_ account: Int64, _ chat: Int64, _ send: @escaping () -> Void) -> Void)?
    /// Set by LumigramUI: the decrypted text of a long message sent as a file, once it was decrypted.
    public static var decryptedFileText: ((_ account: Int64, _ chat: Int64, _ id: Int32) -> String?)?
    /// Set by LumigramUI: a chat's lock, nil where chats can't be encrypted.
    public static var lock: ((_ account: Int64, _ chat: Int64) -> LumigramChatLock?)?
    /// Set by LumigramUI: whether someone's key in this chat changed and the user hasn't dealt with it yet (Verify,
    /// Trust or Keep Previous Key); the lock carries a warning while it did.
    public static var keyChanged: ((_ account: Int64, _ chat: Int64) -> Bool)?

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

/// An encrypted message's text, or a long one's sent as a file, read now: its decrypted text, nil to take the
/// message as Telegram would.
public func lumigramReplyText(_ text: String, account: Int64, chat: Int64, author: Int64?, incoming: Bool, stableId: UInt32, id: Int32, languageCode: String) -> String? {
    let message = LumigramEncryption.Message(text: text, account: account, chat: chat, author: author, incoming: incoming, trustedSender: true, stableId: stableId, id: id)
    if LumigramEncryption.isMessage(text) || LumigramEncryption.isClearsigned(text) {
        return LumigramEncryption.show?(message)?.text
    }
    if LumigramEncryption.isKeyMessage(text) {
        return LumigramStrings(languageCode: languageCode)[.encryptionKey]
    }
    return LumigramEncryption.decryptedFileText?(account, chat, id)
}

/// Whether the notification service donates a message to Siri: not with Keep Chats Out of Siri on, which also keeps
/// decrypted notification text out of it.
public func lumigramDonatesToSiri() -> Bool {
    return !LumigramSettings.shared[.keepChatsOutOfSiri]
}

func lumigramChatListPreview(_ text: String, languageCode: String, account: Int64, chat: Int64, unread: Bool, isMessageRow: Bool) -> String {
    if !isMessageRow, lumigramHidesPreview(account: account, chat: chat) {
        return unread ? LumigramStrings(languageCode: languageCode)[.newMessage] : ""
    }
    return LumigramStrings(languageCode: languageCode).named(text) ?? text
}

/// A notification's text when the notification service didn't decrypt it (`lumigramNotificationText`).
public func lumigramNotificationBody(_ body: String) -> String {
    return LumigramStrings.app.named(body) ?? body
}

/// A notification's text in a chat with hidden previews, in the language the app last showed.
public func lumigramNewMessageText() -> String {
    return LumigramStrings.app[.newMessage]
}

/// The texts Telegram's own modules show, which have a language code but no LumigramStrings of their own.
extension LumigramStrings {
    /// What a preview says for text that is OpenPGP (a message, an encrypted file's name, a key), nil for other text.
    public func named(_ text: String) -> String? {
        if text.contains(LumigramEncryption.messageHeader) || text == LumigramEncryption.mediaFileName {
            return self[.encryptedMessage]
        } else if LumigramEncryption.isKeyMessage(text) {
            return self[.encryptionKey]
        }
        return nil
    }

    /// What a decrypted file holds, in Telegram's words, by the kind in its details (`LumigramMediaDetails.Kind`); a
    /// sticker with its emoji.
    public func media(_ kind: String, emoji: String? = nil) -> String {
        switch kind {
        case "photo":
            return self[.mediaPhoto]
        case "video":
            return self[.mediaVideo]
        case "round":
            return self[.mediaRound]
        case "gif":
            return "GIF"
        case "voice":
            return self[.mediaVoice]
        case "audio":
            return self[.mediaAudio]
        case "sticker":
            return [self[.mediaSticker], emoji ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        default:
            return self[.mediaFile]
        }
    }

    /// The lock's three states, the same words everywhere.
    public func lock(_ lock: LumigramChatLock) -> String {
        switch lock {
        case .encrypted:
            return self[.lockEncrypted]
        case .notEncrypted:
            return self[.lockNotEncrypted]
        case .waiting:
            return self[.lockWaiting]
        }
    }
}

func lumigramShareConfirmation(peerIds: [Int64], account: Int64, languageCode: String) -> LumigramShareConfirmation? {
    let encrypting = LumigramEncryptedChats.peers(account: account)
    let chats = peerIds.filter { encrypting.contains($0) && !LumigramEncryptedChats.hasPlainOnce(account: account, peerId: $0) }
    guard !chats.isEmpty else {
        return nil
    }
    let strings = LumigramStrings(languageCode: languageCode)
    return LumigramShareConfirmation(text: strings[.shareNotEncrypted], sendWithoutEncrypting: strings[.sendWithoutEncrypting], confirm: {
        for chat in chats {
            LumigramEncryptedChats.allowPlainOnce(account: account, peerId: chat, lifetime: LumigramEncryptedChats.shareLifetime)
        }
    })
}
