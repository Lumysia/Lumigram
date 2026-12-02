import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import LumigramCore
import LumigramText

/// Encrypted messages where Telegram describes a message in a line (a chat list row, its search results, the in-app
/// banner) are given to it as the chat shows them, so it reads as for any chat: the decrypted text with its
/// formatting, "Photo", a sticker's emoji, a caption. What this device can't read (yet) is named in plain words.
enum LumigramEncryptedPreview {
    private static let queue = Queue(name: "lumigram.encrypted-preview")
    private static let lock = NSLock()
    private static var reading = Set<String>()

    enum Reading {
        /// Decrypt what isn't yet right away.
        case now
        /// Show what is decrypted already; decrypt the rest off the main thread and draw the message again, so a
        /// chat list row never waits for it.
        case later
        /// Show nothing decrypted.
        case never
    }

    static func messages(_ messages: [EngineRawMessage], context: AccountContext, reading: Reading) -> [EngineRawMessage] {
        return messages.map { self.message($0, context: context, reading: reading) }
    }

    private static func message(_ message: EngineRawMessage, context: AccountContext, reading: Reading) -> EngineRawMessage {
        guard LumigramEncryptionEngine.isEncryptableChat(message.id.peerId.toInt64()) else {
            return message
        }
        let account = context.account.peerId.toInt64()
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let named = { (text: String) -> EngineRawMessage in
            return message.withUpdatedMedia([]).withUpdatedText(text).withUpdatedAttributes(message.attributes.filter { !($0 is TextEntitiesMessageAttribute) })
        }
        // An encrypted file shows as its decrypted media or long text once decrypted (when its chat shows it).
        let shownMessage = reading == .never ? message : LumigramEncryptedMedia.shownMessage(message, context: context)
        if shownMessage.media.contains(where: { ($0 as? TelegramMediaFile)?.fileName == LumigramEncryption.mediaFileName }) {
            return named(strings[.encryptedMessage])
        }
        let text = shownMessage.text
        if LumigramEncryption.isKeyMessage(text) {
            return named(strings[.encryptionKey])
        }
        guard LumigramEncryption.isMessage(text) || LumigramEncryption.isClearsigned(text) else {
            return shownMessage
        }
        let shown = LumigramEncryption.Message(text: text, account: account, chat: message.id.peerId.toInt64(), author: message.author?.id.toInt64(), incoming: message.flags.contains(.Incoming), trustedSender: message.forwardInfo == nil, stableId: message.stableId, id: message.id.id, timestamp: message.timestamp, origin: LumigramEncryptionEngine.origin(message))
        guard reading == .now || (reading == .later && LumigramEncryptionEngine.isRead(shown)) else {
            if reading == .later {
                self.readLater(shown, id: message.id, context: context)
            }
            return named(strings[.encryptedMessage])
        }
        guard let readable = LumigramEncryptionEngine.readText(shown) else {
            return named(strings[.encryptedMessage])
        }
        return LumigramEncryptionEngine.shownMessage(message, account: account).withUpdatedText(readable)
    }

    private static func readLater(_ shown: LumigramEncryption.Message, id: EngineMessage.Id, context: AccountContext) {
        let key = "\(shown.account):\(shown.chat):\(shown.stableId)"
        self.lock.lock()
        let first = self.reading.insert(key).inserted
        self.lock.unlock()
        guard first else {
            return
        }
        self.queue.async {
            let readable = LumigramEncryptionEngine.readText(shown) != nil
            self.lock.lock()
            self.reading.remove(key)
            self.lock.unlock()
            if readable {
                LumigramEncryptedMedia.redisplay(context: context, ids: [id])
            }
        }
    }
}

/// The messages of an in-app notification banner: decrypted as the chat shows them with Show Text in Notifications
/// on, else named.
public func lumigramNotificationMessages(_ messages: [EngineRawMessage], context: AccountContext) -> [EngineRawMessage] {
    return LumigramEncryptedPreview.messages(messages, context: context, reading: LumigramSettings.shared[.encryptedNotificationText] ? .now : .never)
}
