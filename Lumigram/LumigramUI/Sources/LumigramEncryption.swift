import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TextFormat
import LumigramCore
import LumigramPGP

/// The account's own key with what the others need from it.
struct LumigramOwnKeyInfo {
    let secretKey: String
    let info: LumigramPGP.KeyInfo
}

/// Encrypted one-to-one chats: what a message shows, what a chat's state is, and what goes out when sending.
enum LumigramEncryptionEngine {
    private static let lock = NSLock()
    private static var ownInfo: [Int64: LumigramOwnKeyInfo] = [:]
    private static let shown = NSCache<NSString, ShownBox>()
    private static let inspected = NSCache<NSString, InspectedBox>()

    final class ShownBox: NSObject {
        let outcome: Outcome
        init(_ outcome: Outcome) {
            self.outcome = outcome
        }
    }

    private final class InspectedBox: NSObject {
        let info: LumigramPGP.KeyInfo?
        init(_ info: LumigramPGP.KeyInfo?) {
            self.info = info
        }
    }

    enum Signer {
        case partner, own, newKey, unsigned, other, bad
    }

    enum Outcome {
        case decrypted(String, Signer)
        case failed(String)
    }

    static func start() {
        LumigramEncryption.show = { message in
            return self.show(message)
        }
        LumigramEncryption.chatState = { account, chat in
            return self.state(account: account, chat: chat)
        }
        let _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            self.shown.removeAllObjects()
        }
    }

    static func isUserChat(_ peerId: Int64) -> Bool {
        return EnginePeer.Id(peerId).namespace == Namespaces.Peer.CloudUser
    }

    static func ownKey(account: Int64) -> LumigramOwnKeyInfo? {
        self.lock.lock()
        if let info = self.ownInfo[account] {
            self.lock.unlock()
            return info
        }
        self.lock.unlock()
        guard let secretKey = LumigramOwnKey.load(account: account), let result = try? LumigramPGP.importSecret(armored: secretKey, passphrase: "") else {
            return nil
        }
        let info = LumigramOwnKeyInfo(secretKey: secretKey, info: result.key)
        self.lock.lock()
        self.ownInfo[account] = info
        self.lock.unlock()
        return info
    }

    /// Stores a new own key for the account and forgets everything derived from the old one.
    static func setOwnKey(_ key: LumigramPGP.SecretKey?, account: Int64) -> Bool {
        if let key {
            guard LumigramOwnKey.save(key.secretKey, account: account) else {
                return false
            }
        } else {
            LumigramOwnKey.delete(account: account)
        }
        self.lock.lock()
        self.ownInfo[account] = nil
        self.lock.unlock()
        self.shown.removeAllObjects()
        return true
    }

    static func forgetDecrypted() {
        self.shown.removeAllObjects()
    }

    static func state(account: Int64, chat: Int64) -> LumigramEncryption.ChatState {
        guard LumigramSettings.shared[.encryptedMessages], self.isUserChat(chat), chat != account else {
            return .off
        }
        let entry = LumigramEncryptionStore.shared(account: account).peer(chat)
        guard entry.key != nil, !entry.sendUnencrypted, self.ownKey(account: account) != nil else {
            return .off
        }
        return entry.pending == nil ? .on : .paused
    }

    // MARK: Showing messages

    private static func show(_ message: LumigramEncryption.Message) -> LumigramEncryption.Shown? {
        guard LumigramSettings.shared[.encryptedMessages], self.isUserChat(message.chat) else {
            return nil
        }
        if LumigramEncryption.isMessage(message.text) {
            switch self.outcome(message) {
            case let .decrypted(text, signer):
                let trusted = signer == .partner || signer == .own
                return LumigramEncryption.Shown(text: text, mark: trusted ? "🔒" : "⚠️")
            case .failed:
                return nil
            }
        }
        return self.showKeyMessage(message)
    }

    private static func cacheKey(_ message: LumigramEncryption.Message) -> NSString {
        return "\(message.account):\(message.chat):\(message.stableId):\(message.text.hashValue)" as NSString
    }

    /// Decrypts once per message and keeps the result in memory only (cleared when the app goes to the background).
    static func outcome(_ message: LumigramEncryption.Message) -> Outcome {
        let key = self.cacheKey(message)
        if let cached = self.shown.object(forKey: key) {
            return cached.outcome
        }
        let outcome = self.decrypt(message)
        self.shown.setObject(ShownBox(outcome), forKey: key)
        return outcome
    }

    private static func decrypt(_ message: LumigramEncryption.Message) -> Outcome {
        guard LumigramSettings.shared[.encryptedMessages] else {
            return .failed("off")
        }
        guard let own = self.ownKey(account: message.account) else {
            return .failed("noKey")
        }
        let entry = LumigramEncryptionStore.shared(account: message.account).peer(message.chat)
        var senders: [String] = []
        if message.incoming {
            senders += [entry.key?.publicKey, entry.pending?.publicKey].compactMap { $0 }
        } else {
            senders.append(own.info.publicKey)
        }
        do {
            let result = try LumigramPGP.decrypt(message: message.text, secretKey: own.secretKey, senders: senders)
            let signer: Signer
            switch result.signature {
            case let .verified(fingerprint):
                if !message.incoming {
                    signer = .own
                } else if fingerprint == entry.key?.fingerprint {
                    signer = .partner
                } else {
                    signer = .newKey
                }
            case .unsigned:
                signer = .unsigned
            case .unknownSigner:
                signer = .other
            case .bad:
                signer = .bad
            }
            return .decrypted(result.text, signer)
        } catch let failure as LumigramPGP.Failure {
            return .failed(failure.code.rawValue)
        } catch {
            return .failed("internal")
        }
    }

    /// The armored public key block in a message, if it has exactly one.
    static func keyBlock(_ text: String) -> String? {
        guard let start = text.range(of: LumigramEncryption.keyHeader), let end = text.range(of: LumigramEncryption.keyFooter, range: start.upperBound ..< text.endIndex) else {
            return nil
        }
        if text.range(of: LumigramEncryption.keyHeader, range: end.upperBound ..< text.endIndex) != nil {
            return nil
        }
        return String(text[start.lowerBound ..< end.upperBound])
    }

    static func inspect(_ block: String) -> LumigramPGP.KeyInfo? {
        let key = block as NSString
        if let cached = self.inspected.object(forKey: key) {
            return cached.info
        }
        let info = try? LumigramPGP.inspectPublic(block)
        self.inspected.setObject(InspectedBox(info), forKey: key)
        return info
    }

    /// A key message in a one-to-one chat. An incoming one from the chat partner (not forwarded) adds their key the
    /// first time it is shown; a different key later waits for the user to accept it.
    private static func showKeyMessage(_ message: LumigramEncryption.Message) -> LumigramEncryption.Shown? {
        guard LumigramEncryption.isKeyMessage(message.text), message.trustedSender, let block = self.keyBlock(message.text), let info = self.inspect(block) else {
            return nil
        }
        let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
        if !message.incoming {
            return info.fingerprint == self.ownKey(account: message.account)?.info.fingerprint ? LumigramEncryption.Shown(text: strings.ownKeyBubble, mark: nil) : nil
        }
        guard message.author == message.chat else {
            return nil
        }
        let entry = LumigramEncryptionStore.shared(account: message.account).update(message.chat) { entry in
            let key = LumigramPeerKey.Key(fingerprint: info.fingerprint, publicKey: info.publicKey)
            if entry.key == nil {
                entry.key = key
            } else if entry.key?.fingerprint != info.fingerprint && entry.pending?.fingerprint != info.fingerprint && !entry.retired.contains(info.fingerprint) {
                entry.pending = key
            }
        }
        if entry.key?.fingerprint == info.fingerprint {
            return LumigramEncryption.Shown(text: entry.verified ? strings.keyInUseVerified : strings.keyInUse, mark: nil)
        } else if entry.pending?.fingerprint == info.fingerprint {
            return LumigramEncryption.Shown(text: strings.keyChangedBubble, mark: nil)
        } else {
            return LumigramEncryption.Shown(text: strings.oldKey, mark: nil)
        }
    }

    // MARK: Sending

    enum Outgoing {
        case plain
        case encrypted([String])
        case refused(String)
    }

    static func keyMessage(_ own: LumigramOwnKeyInfo, strings: LumigramStrings) -> String {
        return "\(strings.keyMessageIntro)\n\(strings.fingerprint): \(lumigramGroupedFingerprint(own.info.fingerprint))\n\n\(own.info.publicKey)"
    }

    /// What to send for `text` in a chat: the text itself, or its encrypted pieces, preceded by our key message the
    /// first time (or after our key changed).
    static func outgoing(_ text: String, account: Int64, chat: Int64, strings: LumigramStrings) -> Outgoing {
        switch self.state(account: account, chat: chat) {
        case .off:
            return .plain
        case .paused:
            return .refused(strings.encryptionPausedAlert)
        case .on:
            break
        }
        let store = LumigramEncryptionStore.shared(account: account)
        guard let own = self.ownKey(account: account), let partner = store.peer(chat).key else {
            return .refused(strings.cantEncrypt)
        }
        guard let messages = try? LumigramPGP.encrypt(text: text, recipients: [partner.publicKey], secretKey: own.secretKey) else {
            return .refused(strings.cantEncrypt)
        }
        var texts: [String] = []
        if store.peer(chat).sentOwnKey != own.info.fingerprint {
            texts.append(self.keyMessage(own, strings: strings))
            store.update(chat) { $0.sentOwnKey = own.info.fingerprint }
        }
        return .encrypted(texts + messages)
    }

    /// Sends our key message to a chat, the user's consent to encrypted messages there.
    static func sendKey(context: AccountContext, peerId: EnginePeer.Id) {
        guard let own = self.ownKey(account: context.account.peerId.toInt64()) else {
            return
        }
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let text = self.keyMessage(own, strings: strings)
        LumigramEncryptionStore.shared(account: context.account.peerId.toInt64()).update(peerId.toInt64()) {
            $0.sentOwnKey = own.info.fingerprint
            $0.enabled = true
        }
        let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: text, attributes: [OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews])], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    /// Makes a key for the account when it has none: a v4 Ed25519 key named after the account's first name.
    static func ensureOwnKey(context: AccountContext, completion: @escaping () -> Void = {}) {
        let account = context.account.peerId.toInt64()
        guard self.ownKey(account: account) == nil else {
            completion()
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { peer in
            var name = "Lumigram"
            if case let .user(user)? = peer, let firstName = user.firstName, !firstName.isEmpty {
                name = firstName
            }
            if self.ownKey(account: account) == nil, let key = try? LumigramPGP.generate(userId: name) {
                let _ = self.setOwnKey(key, account: account)
            }
            Queue.mainQueue().async {
                completion()
            }
        })
    }
}

func lumigramGroupedFingerprint(_ fingerprint: String) -> String {
    var groups: [String] = []
    var current = ""
    for character in fingerprint {
        current.append(character)
        if current.count == 4 {
            groups.append(current)
            current = ""
        }
    }
    if !current.isEmpty {
        groups.append(current)
    }
    return groups.joined(separator: " ")
}

/// Called once at launch.
public func lumigramStartEncryption() {
    LumigramEncryptionEngine.start()
}

/// Opens a screen on the app's navigation stack, for places that have no controller of their own (a profile row, a
/// message menu).
func lumigramPush(_ context: AccountContext, _ controller: ViewController) {
    (context.sharedContext.mainWindow?.viewController as? NavigationController)?.pushViewController(controller)
}

/// A plain alert with one OK button.
func lumigramAlert(_ context: AccountContext, _ text: String) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: text, actions: [
        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
    ]), on: .root)
}

/// The pieces of a message about to be sent: unchanged, encrypted (one OpenPGP message per piece, formatting
/// dropped), or none when it can't be sent safely, in which case an alert says why and the text stays in the field.
public func lumigramOutgoingPieces(_ pieces: [(text: NSAttributedString, entities: [MessageTextEntity])], context: AccountContext, peerId: EnginePeer.Id?) -> [(text: NSAttributedString, entities: [MessageTextEntity])] {
    guard let peerId, !pieces.isEmpty else {
        return pieces
    }
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    switch LumigramEncryptionEngine.outgoing(pieces.map(\.text.string).joined(), account: context.account.peerId.toInt64(), chat: peerId.toInt64(), strings: strings) {
    case .plain:
        return pieces
    case let .encrypted(texts):
        return texts.map { (text: NSAttributedString(string: $0), entities: []) }
    case let .refused(reason):
        lumigramAlert(context, reason)
        return []
    }
}

/// A reply typed into a notification, encrypted like any other message in an encrypted chat. When it can't be
/// encrypted it isn't sent.
public func lumigramQuickReply(_ messages: [EnqueueMessage], account: Account, peerId: EnginePeer.Id) -> [EnqueueMessage] {
    let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
    var result: [EnqueueMessage] = []
    for message in messages {
        guard case let .message(text, _, _, _, threadId, replyToMessageId, _, _, _, _) = message else {
            result.append(message)
            continue
        }
        switch LumigramEncryptionEngine.outgoing(text, account: account.peerId.toInt64(), chat: peerId.toInt64(), strings: strings) {
        case .plain:
            result.append(message)
        case let .encrypted(texts):
            result += texts.map { EnqueueMessage.message(text: $0, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []) }
        case .refused:
            break
        }
    }
    return result
}

/// Whether the message field should look for link previews: never in an encrypted chat, where fetching one would
/// send the typed link to Telegram's servers.
public func lumigramAllowsLinkPreviews(context: AccountContext, peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return true
    }
    return LumigramEncryptionEngine.state(account: context.account.peerId.toInt64(), chat: peerId.toInt64()) == .off
}

/// Encrypted messages can't be edited: the editor would hold the OpenPGP text.
public func lumigramAllowsEditing(_ text: String) -> Bool {
    return !LumigramEncryption.isMessage(text)
}
