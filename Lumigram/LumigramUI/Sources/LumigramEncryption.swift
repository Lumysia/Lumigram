import Foundation
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TextFormat
import LumigramBase
import LumigramCore
import LumigramPGP

/// The account's own keys: the one in use with what the others need from it, and older ones that still decrypt.
struct LumigramOwnKeyInfo {
    struct Older {
        let fingerprint: String
        let secretKey: String
        let publicKey: String
    }

    let secretKey: String
    let info: LumigramPGP.KeyInfo
    let condition: LumigramOwnKeyCondition
    let older: [Older]
}

/// Encrypted one-to-one chats: what a message shows, what a chat's state is, and what goes out when sending.
enum LumigramEncryptionEngine {
    private static let lock = NSLock()
    private static var ownInfo: [Int64: LumigramOwnKeyInfo] = [:]
    private static let shown = NSCache<NSString, ShownBox>()
    private static let inspected = NSCache<NSString, InspectedBox>()
    static let ownKeys = LumigramOwnKeys(backend: LumigramKeychainBackend(accessGroup: LumigramDefaults.appGroup), fingerprint: { secretKey in
        return (try? LumigramPGP.ownKeyStatus(secretKey: secretKey))?.key.fingerprint
    }, now: {
        return Date().timeIntervalSince1970
    })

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
        /// Their key, and the signature names us as the recipient.
        case partner
        /// Their key, from an app that doesn't name recipients: it could be an older message of theirs sent on.
        case partnerUnaddressed
        case own
        case newKey
        /// Their key, but written for someone else and re-encrypted to us.
        case readdressed
        case unsigned, other, bad
    }

    enum Outcome {
        case decrypted(String, Signer)
        case failed(String)
    }

    static func start(sharedContext: SharedAccountContext) {
        LumigramEncryption.show = { message in
            return self.show(message)
        }
        LumigramEncryption.chatState = { account, chat in
            return self.state(account: account, chat: chat)
        }
        LumigramEncryption.copyLocally = lumigramCopyLocally
        LumigramEncryptedChats.refused = { _, _, refusal, resend in
            Queue.mainQueue().async {
                lumigramRefusedSend(sharedContext, refusal: refusal, resend: resend)
            }
        }
        let _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            self.shown.removeAllObjects()
        }
        // A key that arrived through iCloud Keychain, or was removed there, is picked up on return to the app.
        let _ = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
            self.lock.lock()
            self.ownInfo = [:]
            self.lock.unlock()
        }
        var known = Set<Int64>()
        let _ = (sharedContext.activeAccountContexts
        |> deliverOnMainQueue).start(next: { _, accounts, _ in
            let current = Set(accounts.map { $0.1.account.peerId.toInt64() })
            for account in known.subtracting(current) {
                // Logged out: who it had encrypted chats with doesn't stay on the device. Its key stays in the
                // Keychain (logging back in reads old messages again); Your Key removes it.
                LumigramEncryptionStore.removeAccount(account)
                self.forgetOwnKey(account: account)
            }
            for account in current {
                // Loading publishes the account's encrypted chats for TelegramCore's guard.
                let _ = LumigramEncryptionStore.shared(account: account)
            }
            LumigramEncryptionStore.retiredSwitch.finish(accounts: current)
            known = current
        })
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
        guard let stored = self.ownKeys.load(account: account) else {
            return nil // can't be read right now; try again next time
        }
        var active: (String, LumigramPGP.OwnKeyStatus)?
        var older: [LumigramOwnKeyInfo.Older] = []
        for key in stored {
            guard let status = try? LumigramPGP.ownKeyStatus(secretKey: key.secretKey) else {
                continue
            }
            if active == nil {
                active = (key.secretKey, status)
            } else {
                older.append(LumigramOwnKeyInfo.Older(fingerprint: status.key.fingerprint, secretKey: key.secretKey, publicKey: status.key.publicKey))
            }
        }
        guard let (secretKey, status) = active else {
            return nil
        }
        let condition: LumigramOwnKeyCondition
        switch status.problem {
        case nil:
            condition = .usable
        case .expired?:
            condition = .expired
        default:
            condition = .unusable
        }
        let info = LumigramOwnKeyInfo(secretKey: secretKey, info: status.key, condition: condition, older: older)
        self.lock.lock()
        self.ownInfo[account] = info
        self.lock.unlock()
        return info
    }

    /// The account's own key condition, or nil when the Keychain can't be read now (`.missing`: it can, and holds
    /// no key for the account).
    static func ownKeyCondition(account: Int64) -> LumigramOwnKeyCondition? {
        if let own = self.ownKey(account: account) {
            return own.condition
        }
        return self.ownKeys.load(account: account) == nil ? nil : .missing
    }

    static func forgetOwnKey(account: Int64) {
        self.lock.lock()
        self.ownInfo[account] = nil
        self.lock.unlock()
        self.shown.removeAllObjects()
    }

    /// Stores a key and makes it the account's key in use; earlier keys stay to read older messages.
    static func setOwnKey(_ key: LumigramPGP.SecretKey, account: Int64) -> Bool {
        let saved = self.ownKeys.save(secretKey: key.secretKey, fingerprint: key.key.fingerprint, account: account, synchronizable: LumigramSettings.shared[.encryptionKeySync])
        self.forgetOwnKey(account: account)
        return saved
    }

    static func removeOwnKeys(account: Int64) {
        self.ownKeys.removeAll(account: account)
        self.forgetOwnKey(account: account)
    }

    static func applySyncSetting(account: Int64) -> Bool {
        let ok = self.ownKeys.applySync(LumigramSettings.shared[.encryptionKeySync], account: account)
        self.forgetOwnKey(account: account)
        return ok
    }

    static func forgetDecrypted() {
        self.shown.removeAllObjects()
    }

    static func state(account: Int64, chat: Int64) -> LumigramEncryption.ChatState {
        guard self.isUserChat(chat) else {
            return .off
        }
        let entry = LumigramEncryptionStore.shared(account: account).peer(chat)
        if LumigramEncryptionRules.chatState(entry, own: .usable) == .off {
            return .off
        }
        return LumigramEncryptionRules.chatState(entry, own: self.ownKey(account: account)?.condition ?? .missing)
    }

    // MARK: Showing messages

    private static func show(_ message: LumigramEncryption.Message) -> LumigramEncryption.Shown? {
        guard self.isUserChat(message.chat) else {
            return nil
        }
        if LumigramEncryption.isMessage(message.text) {
            switch self.outcome(message) {
            case let .decrypted(text, signer):
                let trusted = signer == .partner || signer == .partnerUnaddressed || signer == .own
                return LumigramEncryption.Shown(text: text, mark: trusted ? LumigramEncryption.lockMark : LumigramEncryption.warningMark)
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
        guard let own = self.ownKey(account: message.account) else {
            return .failed("noKey")
        }
        let entry = LumigramEncryptionStore.shared(account: message.account).peer(message.chat)
        var senders: [String] = []
        if message.incoming {
            senders += [entry.key?.publicKey, entry.pending?.publicKey].compactMap { $0 }
        } else {
            senders += [own.info.publicKey] + own.older.map(\.publicKey)
        }
        var failure = "internal"
        for secretKey in [own.secretKey] + own.older.map(\.secretKey) {
            do {
                let result = try LumigramPGP.decrypt(message: message.text, secretKey: secretKey, senders: senders)
                return .decrypted(result.text, self.signer(result.signature, incoming: message.incoming, partner: entry.key?.fingerprint))
            } catch let error as LumigramPGP.Failure where error.code == .notForUs {
                failure = error.code.rawValue
            } catch let error as LumigramPGP.Failure {
                return .failed(error.code.rawValue)
            } catch {
                return .failed("internal")
            }
        }
        return .failed(failure)
    }

    private static func signer(_ signature: LumigramPGP.Signature, incoming: Bool, partner: String?) -> Signer {
        switch signature {
        case let .verified(fingerprint, addressed):
            if !incoming {
                return .own
            } else if fingerprint == partner {
                return addressed ? .partner : .partnerUnaddressed
            } else {
                return .newKey
            }
        case .readdressed:
            return .readdressed
        case .unsigned:
            return .unsigned
        case .unknownSigner:
            return .other
        case .bad:
            return .bad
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

    /// The partner's key in a key message (incoming, from the chat partner, not forwarded), with its fingerprint.
    static func partnerKey(_ message: LumigramEncryption.Message) -> LumigramPGP.KeyInfo? {
        guard LumigramEncryptionRules.bringsPartnerKey(incoming: message.incoming, author: message.author, chat: message.chat, trustedSender: message.trustedSender), LumigramEncryption.isKeyMessage(message.text), let block = self.keyBlock(message.text) else {
            return nil
        }
        return self.inspect(block)
    }

    /// A key message in a one-to-one chat. Their key is noted when shown, but encrypts only after the user agreed to
    /// encrypt the chat; a different key later waits for the user to accept it.
    private static func showKeyMessage(_ message: LumigramEncryption.Message) -> LumigramEncryption.Shown? {
        let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
        if !message.incoming {
            guard message.trustedSender, LumigramEncryption.isKeyMessage(message.text), let block = self.keyBlock(message.text), let info = self.inspect(block), let own = self.ownKey(account: message.account) else {
                return nil
            }
            let ours = info.fingerprint == own.info.fingerprint || own.older.contains { $0.fingerprint == info.fingerprint }
            return ours ? LumigramEncryption.Shown(text: strings.ownKeyBubble, mark: nil) : nil
        }
        guard let info = self.partnerKey(message) else {
            return nil
        }
        var bubble: LumigramKeyBubble?
        LumigramEncryptionStore.shared(account: message.account).update(message.chat) { entry in
            bubble = LumigramEncryptionRules.receiveKey(&entry, fingerprint: info.fingerprint, publicKey: info.publicKey, messageId: message.id)
        }
        switch bubble {
        case let .inUse(verified)?:
            return LumigramEncryption.Shown(text: verified ? strings.keyInUseVerified : strings.keyInUse, mark: nil)
        case .offered?:
            return LumigramEncryption.Shown(text: strings.keyOffered, mark: nil)
        case .changed?:
            return LumigramEncryption.Shown(text: strings.keyChangedBubble, mark: nil)
        case .earlier?:
            return LumigramEncryption.Shown(text: strings.oldKey, mark: nil)
        case .rejected?:
            return LumigramEncryption.Shown(text: strings.keyRejectedBubble, mark: nil)
        case nil:
            return nil // the chat's keys can't be read right now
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

    /// Why an encrypted chat can't send right now.
    static func unavailableReason(account: Int64, chat: Int64, strings: LumigramStrings) -> String {
        if LumigramEncryptionStore.shared(account: account).peer(chat).lost {
            return strings.keysLostAlert
        }
        switch self.ownKey(account: account)?.condition {
        case nil, .missing?:
            return strings.ownKeyMissingAlert
        case .expired?:
            return strings.ownKeyExpiredAlert
        case .unusable?, .usable?:
            return strings.ownKeyUnusableAlert
        }
    }

    /// What to send for `text` in a chat: the text itself, or its encrypted pieces (preceded by our key message
    /// after our key changed), or nothing and why.
    static func outgoing(_ text: String, account: Int64, chat: Int64, strings: LumigramStrings) -> Outgoing {
        switch self.state(account: account, chat: chat) {
        case .off:
            return .plain
        case .paused:
            return .refused(strings.encryptionPausedAlert)
        case .unavailable:
            return .refused(self.unavailableReason(account: account, chat: chat, strings: strings))
        case .on:
            break
        }
        let store = LumigramEncryptionStore.shared(account: account)
        guard let own = self.ownKey(account: account), let partner = store.peer(chat).key else {
            return .refused(strings.cantEncrypt)
        }
        // Saved Messages are encrypted to the key in use now, which may be newer than the one they were turned on with.
        let ownChat = chat == account
        let messages: [String]
        do {
            messages = try LumigramPGP.encrypt(text: text, recipients: [ownChat ? own.info.publicKey : partner.publicKey], secretKey: own.secretKey)
        } catch let error as LumigramPGP.Failure where error.code == .expired || error.code == .revoked {
            return .refused(strings.theirKeyExpiredAlert)
        } catch {
            return .refused(strings.cantEncrypt)
        }
        var texts: [String] = []
        if !ownChat, store.peer(chat).sentOwnKey != own.info.fingerprint {
            texts.append(self.keyMessage(own, strings: strings))
            store.update(chat) { $0.sentOwnKey = own.info.fingerprint }
        }
        return .encrypted(texts + messages)
    }

    /// Sends our key message to a chat: the user agreed to encrypt it (after `lumigramConfirmTurnOn`). Saved
    /// Messages get no key message: they are encrypted to our own key.
    static func sendKey(context: AccountContext, peerId: EnginePeer.Id) {
        guard let own = self.ownKey(account: context.account.peerId.toInt64()) else {
            return
        }
        if peerId == context.account.peerId {
            LumigramEncryptionStore.shared(account: context.account.peerId.toInt64()).update(peerId.toInt64()) {
                LumigramEncryptionRules.turnOnOwnChat(&$0, ownFingerprint: own.info.fingerprint, ownPublicKey: own.info.publicKey)
            }
            return
        }
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let text = self.keyMessage(own, strings: strings)
        LumigramEncryptionStore.shared(account: context.account.peerId.toInt64()).update(peerId.toInt64()) {
            LumigramEncryptionRules.turnOn(&$0, ownFingerprint: own.info.fingerprint)
        }
        let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: text, attributes: [OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews])], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    /// The name a new key carries: the account's first name. It is shown to anyone who sees the key.
    static func newKeyName(context: AccountContext, completion: @escaping (String) -> Void) {
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> deliverOnMainQueue).start(next: { peer in
            if case let .user(user)? = peer, let firstName = user.firstName, !firstName.isEmpty {
                completion(firstName)
            } else {
                completion("Lumigram")
            }
        })
    }

    /// Makes a key for the account (v4 Ed25519) and makes it the key in use; completes on the main queue with
    /// whether it was stored.
    static func createOwnKey(name: String, account: Int64, completion: @escaping (Bool) -> Void) {
        Queue.concurrentDefaultQueue().async {
            var saved = false
            if let key = try? LumigramPGP.generate(userId: name) {
                saved = self.setOwnKey(key, account: account)
            }
            Queue.mainQueue().async {
                completion(saved)
            }
        }
    }

    static func createOwnKey(context: AccountContext, completion: @escaping (Bool) -> Void) {
        self.newKeyName(context: context) { name in
            self.createOwnKey(name: name, account: context.account.peerId.toInt64(), completion: completion)
        }
    }

    /// What Turn On does in a chat right now, or nil when it isn't offered.
    static func turnOnAction(account: Int64, chat: Int64) -> LumigramTurnOn? {
        let entry = LumigramEncryptionStore.shared(account: account).peer(chat)
        return LumigramEncryptionRules.turnOnAction(entry, own: self.ownKeyCondition(account: account), keySync: LumigramSettings.shared[.encryptionKeySync])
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

/// Called once at launch, when the shared context exists.
public func lumigramStartEncryption(sharedContext: SharedAccountContext) {
    LumigramEncryptionEngine.start(sharedContext: sharedContext)
}

/// Decrypted text on the pasteboard: this device only (no Universal Clipboard), gone after two minutes.
func lumigramCopyLocally(_ text: String) {
    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120.0)])
}

/// Opens a screen on the app's navigation stack, for places that have no controller of their own (a profile row, a
/// message menu).
func lumigramPush(_ context: AccountContext, _ controller: ViewController) {
    (context.sharedContext.mainWindow?.viewController as? NavigationController)?.pushViewController(controller)
}

/// A plain alert with one OK button.
func lumigramAlert(_ context: AccountContext, _ text: String) {
    lumigramAlert(context.sharedContext, text)
}

func lumigramAlert(_ sharedContext: SharedAccountContext, _ text: String) {
    let presentationData = sharedContext.currentPresentationData.with { $0 }
    sharedContext.mainWindow?.present(textAlertController(sharedContext: sharedContext, title: nil, text: text, actions: [
        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
    ]), on: .root)
}

/// TelegramCore held back something on its way into an encrypted chat: text that isn't encrypted is never sent;
/// photos, files and voice messages go only if the user says so.
private func lumigramRefusedSend(_ sharedContext: SharedAccountContext, refusal: LumigramEncryptedChats.Refusal, resend: (() -> Void)?) {
    let presentationData = sharedContext.currentPresentationData.with { $0 }
    let strings = LumigramStrings(presentationData.strings)
    switch refusal {
    case .text:
        lumigramAlert(sharedContext, strings.plainTextRefused)
    case .media:
        guard let resend else {
            lumigramAlert(sharedContext, strings.mediaRefused)
            return
        }
        sharedContext.mainWindow?.present(textAlertController(sharedContext: sharedContext, title: nil, text: strings.mediaNotEncrypted, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.sendUnencrypted, action: resend),
        ]), on: .root)
    }
}

/// Asks before encrypting a chat: it sends our key, and with it the key's name, to the chat. Without a key on this
/// device the same confirmation creates one first.
func lumigramConfirmTurnOn(context: AccountContext, peerId: EnginePeer.Id, completion: @escaping () -> Void = {}) {
    let account = context.account.peerId.toInt64()
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = LumigramStrings(presentationData.strings)
    let present = { (text: String) in
        context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.turnOn, action: {
                lumigramTurnOn(context: context, peerId: peerId, strings: strings, completion: completion)
            }),
        ]), on: .root)
    }
    let ownChat = peerId == context.account.peerId
    switch LumigramEncryptionEngine.turnOnAction(account: account, chat: peerId.toInt64()) {
    case .sendKey?:
        guard let own = LumigramEncryptionEngine.ownKey(account: account) else {
            return
        }
        present(ownChat ? strings.turnOnOwnChatConfirm : strings.turnOnConfirm(own.info.sharedUserId ?? ""))
    case let .createKey(mayBeSyncing)?:
        LumigramEncryptionEngine.newKeyName(context: context) { name in
            present(ownChat ? strings.turnOnOwnChatCreatesKey(mayBeSyncing: mayBeSyncing) : strings.turnOnCreatesKey(name, mayBeSyncing: mayBeSyncing))
        }
    case nil:
        break
    }
}

/// The user agreed: sends our key, creating it first if there still is none. Asked again here, since a key may have
/// arrived through iCloud Keychain while the confirmation was open.
private func lumigramTurnOn(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings, completion: @escaping () -> Void) {
    let account = context.account.peerId.toInt64()
    switch LumigramEncryptionEngine.turnOnAction(account: account, chat: peerId.toInt64()) {
    case .sendKey?:
        LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
        completion()
    case .createKey?:
        LumigramEncryptionEngine.createOwnKey(context: context) { saved in
            if saved, LumigramEncryptionEngine.ownKeyCondition(account: account) == .usable {
                LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
            } else {
                lumigramAlert(context, strings.createKeyFailed)
            }
            completion()
        }
    case nil:
        completion()
    }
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
/// encrypted it isn't sent, and a notification says so.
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
        case let .refused(reason):
            let content = UNMutableNotificationContent()
            content.title = strings.replyNotSent
            content.body = reason
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lumigram.reply-not-sent.\(peerId.toInt64())", content: content, trigger: nil), withCompletionHandler: nil)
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
