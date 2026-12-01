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
import UndoUI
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
    /// Made because the one before may have leaked: its key message isn't vouched for by older keys.
    let unvouched: Bool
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
        /// Their changed key, waiting for the user.
        case newKey
        /// Their key, in strict mode before the user trusted it.
        case notTrusted
        /// Their key, but written for someone else and re-encrypted to us.
        case readdressed
        case unsigned, other, bad
        /// Forwarded, signed by the key of the person it names as its author.
        case forwardedAuthor
        /// Forwarded from someone hidden, or whose key we don't have: nothing to check the signature against.
        case forwardedUnchecked

        var isTrusted: Bool {
            return self == .partner || self == .partnerUnaddressed || self == .own || self == .forwardedAuthor || self == .forwardedUnchecked
        }
    }

    enum Outcome {
        /// The text, who signed it, and its formatting (only under the author's signature).
        case decrypted(String, Signer, [MessageTextEntity])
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
        LumigramEncryption.decryptedMediaMark = { message in
            return LumigramEncryptedMedia.mark(message)
        }
        LumigramEncryption.confirmUnencryptedSend = { account, chat, send in
            Queue.mainQueue().async {
                let presentationData = sharedContext.currentPresentationData.with { $0 }
                let strings = LumigramStrings(presentationData.strings)
                sharedContext.mainWindow?.present(textAlertController(sharedContext: sharedContext, title: nil, text: strings.sendWithoutEncryptingConfirm, actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: strings.send, action: {
                        lumigramOneOffSend(account: account, chat: chat, plain: true, send: send)
                    }),
                ]), on: .root)
            }
        }
        LumigramEncryption.decryptedFileText = { account, chat, id in
            return LumigramEncryptedMedia.replyText(account: account, chat: chat, id: id)
        }
        LumigramEncryption.sendMenu = { account, chat in
            return lumigramSendMenu(sharedContext: sharedContext, account: account, chat: chat)
        }
        LumigramEncryptedChats.encrypt = { account, peerId, messages, oneOff in
            Queue.mainQueue().async {
                LumigramEncryptedSend.send(sharedContext: sharedContext, account: account, peerId: peerId, messages: messages, oneOff: oneOff)
            }
        }
        LumigramEncryptionStore.changed = { account, peer in
            self.redraw(sharedContext: sharedContext, account: account, peer: peer)
            Queue.mainQueue().async {
                LumigramEncryption.lockChanged(account: account)
            }
        }
        LumigramEncryptionStore.published = { account, peer, entry in
            LumigramSyncKeychain.publish(account: account, peer: peer, entry: entry)
        }
        LumigramEncryption.lock = { account, chat in
            return self.lockState(account: account, chat: chat)
        }
        LumigramEncryption.keyChanged = { account, chat in
            return self.keyChangeWaiting(account: account, chat: chat)
        }
        LumigramEncryption.preview = { messages, context in
            guard let context = context as? AccountContext else {
                return messages
            }
            if let messages = messages as? [EngineRawMessage] {
                return LumigramEncryptedPreview.messages(messages, context: context, reading: .later)
            }
            guard let messages = messages as? [EngineMessage] else {
                return messages
            }
            return LumigramEncryptedPreview.messages(messages.map { $0._asMessage() }, context: context, reading: .later).map { EngineMessage($0) }
        }
        LumigramEncryption.listed = { message, context in
            guard let message = message as? EngineRawMessage, let context = context as? AccountContext else {
                return message
            }
            return LumigramEncryptedMedia.listedMessage(message, context: context)
        }
        LumigramEncryption.resendable = { messages in
            return messages.filter { !(($0 as? EngineRawMessage).map(LumigramEncryptedMedia.isLumigramFile) ?? false) }
        }
        self.keyChangedToast = { account in
            let _ = (sharedContext.activeAccountContexts
            |> take(1)
            |> deliverOnMainQueue).start(next: { _, accounts, _ in
                if let context = accounts.first(where: { $0.1.account.peerId.toInt64() == account })?.1 {
                    lumigramToast(context, LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings).keyChangedToast)
                }
            })
        }
        // Plaintext a decryption left in the temporary directory when the app was stopped mid-way.
        let temporary = NSTemporaryDirectory()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary)) ?? [] where name.hasPrefix("lumigram-") {
            try? FileManager.default.removeItem(atPath: (temporary as NSString).appendingPathComponent(name))
        }
        let _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            self.shown.removeAllObjects()
        }
        // A key or a change from another device that arrived through iCloud Keychain, or was removed there, is
        // picked up on return to the app.
        let _ = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            lumigramPruneAgain()
            self.lock.lock()
            self.ownInfo = [:]
            self.lock.unlock()
            self.pullSynced(sharedContext: sharedContext)
        }
        var known = Set<Int64>()
        let _ = (sharedContext.activeAccountContexts
        |> deliverOnMainQueue).start(next: { _, accounts, _ in
            let current = Set(accounts.map { $0.1.account.peerId.toInt64() })
            for account in known.subtracting(current) {
                // Logged out: who it had encrypted chats with doesn't stay on the device. Its key stays in the
                // Keychain (logging back in reads old messages again); Your Key removes it.
                LumigramEncryptionStore.removeAccount(account)
                LumigramSyncKeychain.removeOwn(account: account)
                LumigramEncryptionSearch.removeAccount(account)
                LumigramShownMessages.shared.removeAccount(account)
                self.forgetOwnKey(account: account)
            }
            for (_, context, _) in accounts {
                self.upgradeOwnKeys(account: context.account.peerId.toInt64())
                self.watchVerification(context: context)
                self.watchGroups(context: context)
            }
            known = current
            self.lock.lock()
            self.accounts = current
            self.lock.unlock()
            self.pullSynced(sharedContext: sharedContext)
        })
    }

    /// The signed-in accounts.
    private static var accounts = Set<Int64>()

    /// Keeps the member lists of the account's encrypted groups current. Loading the store also publishes the
    /// account's encrypted chats for TelegramCore's guard.
    private static func watchGroups(context: AccountContext) {
        let store = LumigramEncryptionStore.shared(account: context.account.peerId.toInt64())
        for (peer, entry) in store.all where entry.isGroup && entry.enabled {
            LumigramEncryptedGroups.watch(context: context, group: EnginePeer.Id(peer))
        }
    }

    /// Takes in what the user's other devices changed (`LumigramSyncKeychain`).
    static func pullSynced(sharedContext: SharedAccountContext) {
        self.lock.lock()
        let accounts = Array(self.accounts)
        self.lock.unlock()
        LumigramSyncKeychain.pull(accounts: accounts, mergeKeys: { stored, incoming in
            return try? LumigramPGP.mergePublic(stored: stored, incoming: incoming)
        }, reset: { cleared in
            Queue.mainQueue().async {
                lumigramClearDecrypted(sharedContext: sharedContext, stopping: cleared)
            }
        }, merged: { changed in
            // A group turned on on another device needs its member list here too.
            let _ = (sharedContext.activeAccountContexts
            |> take(1)
            |> deliverOnMainQueue).start(next: { _, accounts, _ in
                for (_, context, _) in accounts where changed.contains(context.account.peerId.toInt64()) {
                    self.watchGroups(context: context)
                }
            })
        })
    }

    private static var redrawPending: [Int64: Set<Int64>] = [:]

    /// Someone's key state changed (turned on or off, a key accepted, forgotten, trusted, verified): the messages
    /// it decides the look of are drawn again, gathered over a moment so a burst of changes draws once.
    private static func redraw(sharedContext: SharedAccountContext, account: Int64, peer: Int64) {
        Queue.mainQueue().async {
            let first = self.redrawPending.isEmpty
            self.redrawPending[account, default: []].insert(peer)
            guard first else {
                return
            }
            Queue.mainQueue().after(0.25) {
                let pending = self.redrawPending
                self.redrawPending = [:]
                self.forgetDecrypted()
                let _ = (sharedContext.activeAccountContexts
                |> take(1)
                |> deliverOnMainQueue).start(next: { _, accounts, _ in
                    for (account, peers) in pending {
                        guard let context = accounts.first(where: { $0.1.account.peerId.toInt64() == account })?.1 else {
                            continue
                        }
                        var ids: [EngineMessage.Id] = []
                        for peer in peers {
                            for (chat, messages) in LumigramShownMessages.shared.affected(account: account, peer: peer) {
                                ids += messages.map { EngineMessage.Id(peerId: EnginePeer.Id(chat), namespace: Namespaces.Message.Cloud, id: $0) }
                            }
                        }
                        LumigramEncryptedMedia.redisplay(context: context, ids: Array(Set(ids)))
                    }
                })
            }
        }
    }

    private static var upgraded = Set<Int64>()
    private static var verificationWatchers: [Int64: Disposable] = [:]

    /// Emoji verification answers arrive while its screen covers the chat: new messages are read as they come.
    static func watchVerification(context: AccountContext) {
        let account = context.account.peerId.toInt64()
        LumigramSAS.register(context)
        guard self.verificationWatchers[account] == nil else {
            return
        }
        self.verificationWatchers[account] = (context.account.stateManager.notificationMessages
        |> deliverOnMainQueue).start(next: { batches in
            for (messages, _, _, _) in batches {
                for message in messages where message.flags.contains(.Incoming) {
                    let chat = message.id.peerId.toInt64()
                    guard LumigramSAS.session(account: account, chat: chat) != nil, message.author?.id.toInt64() == chat else {
                        continue
                    }
                    var text = message.text
                    if LumigramEncryption.isMessage(text) {
                        let shown = LumigramEncryption.Message(text: text, account: account, chat: chat, author: chat, incoming: true, trustedSender: message.forwardInfo == nil, stableId: message.stableId, id: message.id.id)
                        guard case let .decrypted(decrypted, signer, _) = self.outcome(shown), signer.isTrusted else {
                            continue
                        }
                        text = decrypted
                    }
                    if message.forwardInfo == nil, let sas = LumigramSAS.Message.parse(text) {
                        LumigramSAS.received(sas, context: context, chat: chat, id: message.id.id)
                    }
                }
            }
        })
    }

    /// Once per launch: own keys without a post-quantum subkey get one (the same on every device holding the key, so
    /// iCloud Keychain copies agree). The key message goes out again before the next message in each chat.
    static func upgradeOwnKeys(account: Int64) {
        self.lock.lock()
        let first = self.upgraded.insert(account).inserted
        self.lock.unlock()
        guard first else {
            return
        }
        Queue.concurrentDefaultQueue().async {
            let changed = self.ownKeys.upgrade(account: account) { secretKey in
                guard let upgraded = try? LumigramPGP.withPqSubkey(secretKey: secretKey), upgraded.added else {
                    return nil
                }
                return upgraded.secretKey
            }
            if changed {
                self.forgetOwnKey(account: account)
            } else {
                // Couldn't be read yet (before the first unlock): try again on the next launch of this account.
                if self.ownKeys.load(account: account) == nil {
                    self.lock.lock()
                    self.upgraded.remove(account)
                    self.lock.unlock()
                }
            }
        }
    }

    /// What a chat was last sent of our key: its fingerprint, marked when it carries a post-quantum subkey, so the
    /// key message goes out again once ours gains one.
    static func keyVersion(_ own: LumigramOwnKeyInfo) -> String {
        return own.info.pq == true ? own.info.fingerprint + "+pq" : own.info.fingerprint
    }

    /// Whose signature a message should carry.
    static func origin(_ message: EngineRawMessage) -> LumigramEncryption.Origin {
        return message.forwardInfo.map { LumigramEncryption.Origin.forwarded(from: $0.author?.id.toInt64()) } ?? .author
    }

    static func isUserChat(_ peerId: Int64) -> Bool {
        return EnginePeer.Id(peerId).namespace == Namespaces.Peer.CloudUser
    }

    /// One-to-one chats and groups; channels and secret chats never encrypt this way.
    static func isEncryptableChat(_ peerId: Int64) -> Bool {
        return self.isUserChat(peerId) || LumigramEncryptedGroups.isGroup(peerId)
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
        var active: (String, LumigramPGP.OwnKeyStatus, Bool)?
        var older: [LumigramOwnKeyInfo.Older] = []
        for key in stored {
            guard let status = try? LumigramPGP.ownKeyStatus(secretKey: key.secretKey) else {
                continue
            }
            if active == nil {
                active = (key.secretKey, status, key.unvouched)
            } else {
                older.append(LumigramOwnKeyInfo.Older(fingerprint: status.key.fingerprint, secretKey: key.secretKey, publicKey: status.key.publicKey))
            }
        }
        guard let (secretKey, status, unvouched) = active else {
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
        let info = LumigramOwnKeyInfo(secretKey: secretKey, info: status.key, condition: condition, older: older, unvouched: unvouched)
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

    /// Reset Encryption: every own key of every account, synced copies too. Whether nothing is left.
    static func removeAllOwnKeys() -> Bool {
        let removed = LumigramKeychainBackend(accessGroup: LumigramDefaults.appGroup).removeEverything()
        self.lock.lock()
        self.ownInfo = [:]
        self.lock.unlock()
        return removed
    }

    static func forgetOwnKey(account: Int64) {
        self.lock.lock()
        self.ownInfo[account] = nil
        self.lock.unlock()
        self.shown.removeAllObjects()
    }

    /// Stores a key and makes it the account's key in use; earlier keys stay to read older messages.
    static func setOwnKey(_ key: LumigramPGP.SecretKey, account: Int64, unvouched: Bool = false) -> Bool {
        // An imported key gets its post-quantum subkey before it is stored (new keys have one already).
        let secretKey = (try? LumigramPGP.withPqSubkey(secretKey: key.secretKey))?.secretKey ?? key.secretKey
        let saved = self.ownKeys.save(secretKey: secretKey, fingerprint: key.key.fingerprint, account: account, synchronizable: LumigramSettings.shared[.encryptionKeySync], unvouched: unvouched)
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

    private static var keyChangedToast: ((Int64) -> Void)?

    /// Whether a key in this chat changed and took over without the user dealing with it yet: theirs in a
    /// one-to-one chat, any member's in a group.
    static func keyChangeWaiting(account: Int64, chat: Int64) -> Bool {
        let store = LumigramEncryptionStore.shared(account: account)
        if LumigramEncryptedGroups.isGroup(chat) {
            return (LumigramEncryptedGroups.members(account: account, group: chat) ?? []).contains { store.peer($0).replaced != nil }
        }
        return store.peer(chat).replaced != nil
    }

    /// The message id space of a chat, so key messages are ordered only by ids that compare.
    static func idSpace(_ chat: Int64) -> Int64 {
        return LumigramEncryptionRules.idSpace(chat: chat, isSupergroup: EnginePeer.Id(chat).namespace == Namespaces.Peer.CloudChannel)
    }

    /// The chat's name in signatures, so a message signed for one chat shows as re-sent in another.
    static func chatName(account: Int64, chat: Int64) -> String {
        return LumigramEncryptionRules.chatName(account: account, chat: chat, isGroup: LumigramEncryptedGroups.isGroup(chat))
    }

    /// A chat's lock (Encrypted, Not encrypted, Waiting for their key), nil where chats can't be encrypted.
    static func lockState(account: Int64, chat: Int64) -> LumigramChatLock? {
        guard self.isEncryptableChat(chat) else {
            return nil
        }
        let store = LumigramEncryptionStore.shared(account: account)
        if LumigramEncryptedGroups.isGroup(chat) {
            let members = LumigramEncryptedGroups.members(account: account, group: chat).map { $0.map { store.peer($0) } }
            return LumigramEncryptionRules.groupLock(store.peer(chat), members: members)
        }
        return LumigramEncryptionRules.lock(store.peer(chat))
    }

    static func state(account: Int64, chat: Int64) -> LumigramEncryption.ChatState {
        if LumigramEncryptedGroups.isGroup(chat) {
            guard LumigramEncryptionStore.shared(account: account).peer(chat).enabled else {
                return .off
            }
            return LumigramEncryptedGroups.state(account: account, group: chat, own: self.ownKey(account: account)?.condition ?? .missing)
        }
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
        guard self.isEncryptableChat(message.chat) else {
            return nil
        }
        if LumigramEncryption.isMessage(message.text) || LumigramEncryption.isClearsigned(message.text) || LumigramEncryption.isKeyMessage(message.text) {
            // Drawn again when the author's key state changes (see `redraw`).
            LumigramShownMessages.shared.note(account: message.account, chat: message.chat, id: message.id, author: message.incoming ? message.author : message.account)
        }
        if LumigramEncryption.isMessage(message.text) {
            switch self.outcome(message) {
            case let .decrypted(text, signer, _):
                if let sas = LumigramSAS.Message.parse(text) {
                    if signer.isTrusted {
                        LumigramSAS.shown(sas, account: message.account, chat: message.chat, author: message.author, incoming: message.incoming, trustedSender: message.trustedSender, id: message.id)
                    }
                    let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
                    return LumigramEncryption.Shown(text: LumigramSAS.shownText(sas, incoming: message.incoming, strings: strings), mark: signer.isTrusted ? LumigramEncryption.lockMark : LumigramEncryption.warningMark)
                }
                if signer.isTrusted, let notice = self.verifiedNoticeText(text, message: message) {
                    return LumigramEncryption.Shown(text: notice, mark: LumigramEncryption.lockMark)
                }
                return LumigramEncryption.Shown(text: text, mark: signer.isTrusted ? LumigramEncryption.lockMark : LumigramEncryption.warningMark)
            case .failed("notForUs"):
                // Someone's OpenPGP message for other people: shown as it is, saying so.
                let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
                return LumigramEncryption.Shown(text: strings.encryptedForSomeoneElse + "\n\n" + message.text, mark: nil)
            case .failed:
                return nil
            }
        }
        if LumigramEncryption.isClearsigned(message.text) {
            return self.showClearsigned(message)
        }
        if let sas = LumigramSAS.Message.parse(message.text) {
            LumigramSAS.shown(sas, account: message.account, chat: message.chat, author: message.author, incoming: message.incoming, trustedSender: message.trustedSender, id: message.id)
            let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
            return LumigramEncryption.Shown(text: LumigramSAS.shownText(sas, incoming: message.incoming, strings: strings), mark: nil)
        }
        return self.showKeyMessage(message)
    }

    /// A message shown as something else (decrypted, a key, a note) as the chat shows it: with the formatting the
    /// signature of an encrypted one carries, never what came with it from the server, which would be laid over the
    /// text shown in its place.
    static func shownMessage(_ message: EngineRawMessage, account: Int64) -> EngineRawMessage {
        guard LumigramEncryption.isShownInPlace(message.text), self.isEncryptableChat(message.id.peerId.toInt64()) else {
            return message
        }
        var attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) }
        let shown = LumigramEncryption.Message(text: message.text, account: account, chat: message.id.peerId.toInt64(), author: message.author?.id.toInt64(), incoming: message.flags.contains(.Incoming), trustedSender: message.forwardInfo == nil && !message.attributes.contains(where: { $0 is InlineBotMessageAttribute }), stableId: message.stableId, id: message.id.id, timestamp: message.timestamp, origin: self.origin(message))
        // Formatting belongs to the decrypted text as it is, not to a note shown in its place.
        if LumigramEncryption.isMessage(shown.text), case let .decrypted(text, _, entities) = self.outcome(shown), !entities.isEmpty, self.show(shown)?.text == text {
            attributes.append(TextEntitiesMessageAttribute(entities: entities))
        }
        return message.withUpdatedAttributes(attributes)
    }

    // MARK: Verified in person

    static let verifiedMarker = LumigramVerifyNote.marker

    /// "I verified your key", sent after scanning the other phone's code: signed in the clear, naming the key that
    /// was verified and the key that did it, with a MAC under the secret read from that phone's QR code (`secret`),
    /// so it can tell the scan happened. In an encrypted chat it is encrypted like any message.
    static func sendVerifiedNotice(context: AccountContext, peerId: EnginePeer.Id, secret: String?) {
        let account = context.account.peerId.toInt64()
        guard let own = self.ownKey(account: account), let theirs = LumigramEncryptionStore.shared(account: account).peer(peerId.toInt64()).key else {
            return
        }
        let mac = secret.flatMap { try? LumigramPGP.Sas.noteMac(secret: $0, scanner: own.info.fingerprint, shown: theirs.fingerprint) }
        let note = LumigramVerifyNote(shown: theirs.fingerprint, scanner: own.info.fingerprint, mac: mac)
        guard let signed = try? LumigramPGP.clearsign(note.text, secretKey: own.secretKey) else {
            return
        }
        let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: signed, attributes: [OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews])], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    /// The notice inside `text` (a cleartext-signed message, maybe decrypted from an encrypted one), when it is a
    /// valid one for this chat: from them, about our current key and theirs; or ours, about theirs. `proven`: theirs,
    /// and its MAC matches the secret our QR code showed, so it may verify their key with a tap.
    static func verifiedNotice(_ text: String, message: LumigramEncryption.Message) -> (incoming: Bool, current: Bool, proven: Bool)? {
        guard LumigramEncryptionEngine.isUserChat(message.chat), message.chat != message.account, LumigramEncryption.isClearsigned(text) else {
            return nil
        }
        let inner = LumigramEncryption.Message(text: text, account: message.account, chat: message.chat, author: message.author, incoming: message.incoming, trustedSender: message.trustedSender, stableId: message.stableId, id: message.id, timestamp: message.timestamp, origin: message.origin)
        guard case let .decrypted(signed, signer, _)? = self.clearsignedOutcome(inner), signer.isTrusted, let note = LumigramVerifyNote(signed), let own = self.ownKey(account: message.account), let theirs = LumigramEncryptionStore.shared(account: message.account).peer(message.chat).key else {
            return nil
        }
        if message.incoming {
            let current = note.shown == own.info.fingerprint && note.scanner == theirs.fingerprint
            let proven = current && LumigramVerifySecrets.shared.proves(note, account: message.account, chat: message.chat, own: own.info.fingerprint, theirs: theirs.fingerprint, check: { secret, scanner, shown, mac in
                return (try? LumigramPGP.Sas.checkNoteMac(secret: secret, scanner: scanner, shown: shown, mac: mac)) ?? false
            })
            return (true, current, proven)
        }
        return (false, note.shown == theirs.fingerprint && note.scanner == own.info.fingerprint, false)
    }

    private static func verifiedNoticeText(_ text: String, message: LumigramEncryption.Message) -> String? {
        guard let notice = self.verifiedNotice(text, message: message) else {
            return nil
        }
        let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
        if !notice.incoming {
            return strings.youVerifiedThem
        }
        let verified = LumigramEncryptionStore.shared(account: message.account).peer(message.chat).verified
        return notice.proven && !verified ? strings.theyVerifiedYouAsk : strings.theyVerifiedYou
    }

    /// A cleartext-signed message: its text, marked as signed when the signature is the author's.
    private static func showClearsigned(_ message: LumigramEncryption.Message) -> LumigramEncryption.Shown? {
        if let notice = self.verifiedNoticeText(message.text, message: message) {
            return LumigramEncryption.Shown(text: notice, mark: LumigramEncryption.signedMark)
        }
        guard case let .decrypted(text, signer, _)? = self.clearsignedOutcome(message) else {
            return nil
        }
        return LumigramEncryption.Shown(text: text, mark: signer.isTrusted ? LumigramEncryption.signedMark : LumigramEncryption.warningMark)
    }

    /// The verdict on a cleartext-signed message (checked once, kept in memory), nil if it isn't one Lumigram reads.
    static func clearsignedOutcome(_ message: LumigramEncryption.Message) -> Outcome? {
        let key = "signed:" + (self.cacheKey(message) as String) as NSString
        if let cached = self.shown.object(forKey: key) {
            return cached.outcome
        }
        let senders = self.senders(for: message)
        guard let verified = try? LumigramPGP.verifyClearsigned(message.text, senders: senders.publicKeys) else {
            return nil
        }
        let outcome = Outcome.decrypted(verified.text, self.signer(verified.signature, message: message, senders: senders), [])
        self.shown.setObject(ShownBox(outcome), forKey: key)
        return outcome
    }

    private static func cacheKey(_ message: LumigramEncryption.Message) -> NSString {
        return "\(message.account):\(message.chat):\(message.stableId):\(message.origin):\(message.text.hashValue)" as NSString
    }

    /// Whether an encrypted or signed message was read already, so showing it costs nothing.
    static func isRead(_ message: LumigramEncryption.Message) -> Bool {
        let key = self.cacheKey(message)
        return self.shown.object(forKey: LumigramEncryption.isMessage(message.text) ? key : "signed:" + (key as String) as NSString) != nil
    }

    /// The text the chat shows for an encrypted or signed message, reading it first if needed; nil when this device
    /// can't read it.
    static func readText(_ message: LumigramEncryption.Message) -> String? {
        if LumigramEncryption.isMessage(message.text) {
            guard case .decrypted = self.outcome(message) else {
                return nil
            }
        } else if !LumigramEncryption.isClearsigned(message.text) || self.clearsignedOutcome(message) == nil {
            return nil
        }
        return self.show(message)?.text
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
        let senders = self.senders(for: message)
        var failure = "internal"
        for secretKey in [own.secretKey] + own.older.map(\.secretKey) {
            do {
                let result = try LumigramPGP.decrypt(message: message.text, secretKey: secretKey, senders: senders.publicKeys, chat: self.chatName(account: message.account, chat: message.chat))
                self.noteDetails(Details(quantumSafe: result.quantumSafe, recipients: result.recipients), text: message.text)
                let signer = self.signer(result.signature, message: message, senders: senders)
                return .decrypted(result.text, signer, signer.isTrusted ? LumigramEncryptedEntities.entities(result.notations, text: result.text) : [])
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

    /// The keys a message's signature is checked against, and which of them a fingerprint is.
    struct Senders {
        let publicKeys: [String]
        let match: (String) -> LumigramSignerKey?
    }

    /// Who may have signed `message`: for their messages the author's key, whether or not the chat encrypts now,
    /// the keys they used before and a changed key waiting for the user; ours for our own messages. A forwarded
    /// message is checked against whoever its forward header names.
    static func senders(for message: LumigramEncryption.Message) -> Senders {
        let none = Senders(publicKeys: [], match: { _ in nil })
        let store = LumigramEncryptionStore.shared(account: message.account)
        if case let .forwarded(from) = message.origin {
            guard let from else {
                return none
            }
            if from == message.account {
                return self.ownSenders(account: message.account)
            }
            let entry = store.peer(from)
            return Senders(publicKeys: LumigramEncryptionRules.signatureKeys(entry).map(\.publicKey), match: { fingerprint in
                LumigramEncryptionRules.signerKey(entry, fingerprint: fingerprint, strict: false)
            })
        }
        if !message.incoming {
            return self.ownSenders(account: message.account)
        }
        guard let author = message.author else {
            return none
        }
        // In a group the author's own entry holds their key; in a one-to-one chat that is the chat's entry.
        let entry = store.peer(LumigramEncryptedGroups.isGroup(message.chat) ? author : message.chat)
        let strict = store.peer(message.chat).strict
        return Senders(publicKeys: LumigramEncryptionRules.signatureKeys(entry).map(\.publicKey), match: { fingerprint in
            LumigramEncryptionRules.signerKey(entry, fingerprint: fingerprint, strict: strict)
        })
    }

    private static func ownSenders(account: Int64) -> Senders {
        guard let own = self.ownKey(account: account) else {
            return Senders(publicKeys: [], match: { _ in nil })
        }
        let ours = Set([own.info.fingerprint] + own.older.map(\.fingerprint))
        return Senders(publicKeys: [own.info.publicKey] + own.older.map(\.publicKey), match: { ours.contains($0) ? .theirs : nil })
    }

    private static func signer(_ signature: LumigramPGP.Signature, message: LumigramEncryption.Message, senders: Senders) -> Signer {
        if case .forwarded = message.origin {
            return self.forwardedSigner(signature.fingerprint.flatMap(senders.match), senders: senders)
        }
        if !message.incoming {
            // What we sent: ours, or a copy of someone else's message (forwarded without their name).
            if case .bad = signature {
                return .bad
            }
            return signature.fingerprint.flatMap(senders.match) == .theirs ? .own : .forwardedUnchecked
        }
        switch signature {
        case let .verified(fingerprint, addressed):
            switch senders.match(fingerprint) {
            case .theirs?:
                return addressed ? .partner : .partnerUnaddressed
            case .notTrusted?:
                return .notTrusted
            case .newKey?:
                return .newKey
            case nil:
                return .other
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

    /// A forwarded message's signer, from the key that made a valid signature (`signerKey`), nil for none.
    static func forwardedSigner(_ signerKey: LumigramSignerKey?, senders: Senders) -> Signer {
        let known = !senders.publicKeys.isEmpty
        guard LumigramEncryptionRules.forwardShowsLock(authorKeyKnown: known, signer: signerKey) else {
            return .other
        }
        return known ? .forwardedAuthor : .forwardedUnchecked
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

    /// The author's key in a key message: our marked format only (a key pasted by hand is an offer, see
    /// `pastedKey`), sent by the chat partner in their one-to-one chat or by a member in a group, in their own name.
    static func partnerKey(_ message: LumigramEncryption.Message) -> LumigramPGP.KeyInfo? {
        return self.partnerKeyBlock(message).flatMap(self.inspect)
    }

    /// The key block of a key message that may bring the author's key, before it is checked.
    private static func partnerKeyBlock(_ message: LumigramEncryption.Message) -> String? {
        let brings = LumigramEncryptedGroups.isGroup(message.chat)
            ? LumigramEncryptionRules.bringsMemberKey(incoming: message.incoming, author: message.author, chat: message.chat, trustedSender: message.trustedSender)
            : LumigramEncryptionRules.bringsPartnerKey(incoming: message.incoming, author: message.author, chat: message.chat, trustedSender: message.trustedSender)
        guard brings, LumigramEncryption.isMarkedKeyMessage(message.text) else {
            return nil
        }
        return self.keyBlock(message.text)
    }

    /// A key message carrying a revoked copy of the author's stored key: the revocation is merged into the stored
    /// copy, which then encrypts no more. A revoked copy of any other key is ignored.
    private static func revokedKeyMessage(_ message: LumigramEncryption.Message, strings: LumigramStrings) -> LumigramEncryption.Shown? {
        guard let block = self.partnerKeyBlock(message) else {
            return nil
        }
        let owner = LumigramEncryptedGroups.isGroup(message.chat) ? (message.author ?? message.chat) : message.chat
        let store = LumigramEncryptionStore.shared(account: message.account)
        guard let current = store.peer(owner).key, let merged = try? LumigramPGP.mergePublic(stored: current.publicKey, incoming: block) else {
            return nil
        }
        do {
            _ = try LumigramPGP.inspectPublic(merged)
            return nil
        } catch let error as LumigramPGP.Failure where error.code == .revoked {
            store.update(owner) { entry in
                if entry.key?.fingerprint == current.fingerprint {
                    entry.key?.publicKey = merged
                }
            }
            return LumigramEncryption.Shown(text: strings.keyRevokedBubble, mark: nil)
        } catch {
            return nil
        }
    }

    /// A public key someone pasted into a message by hand: never taken on its own, only offered ("Add This Key").
    static func pastedKey(_ message: LumigramEncryption.Message) -> LumigramPGP.KeyInfo? {
        guard message.incoming, message.author != nil, LumigramEncryption.isKeyMessage(message.text), !LumigramEncryption.isMarkedKeyMessage(message.text), let block = self.keyBlock(message.text) else {
            return nil
        }
        return self.inspect(block)
    }

    /// Whether the key in `block` is certified by `current` (the author's key we trust), cached like `inspect`.
    private static func vouched(_ block: String, by current: String) -> Bool {
        let key = "vouched:\(current.hashValue):" + block as NSString
        if let cached = self.inspected.object(forKey: key) {
            return cached.info != nil
        }
        let fingerprints = (try? LumigramPGP.certifiedBy(block, certifiers: [current])) ?? []
        let info = fingerprints.isEmpty ? nil : self.inspect(block)
        self.inspected.setObject(InspectedBox(info), forKey: key)
        return info != nil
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
            return ours ? LumigramEncryption.Shown(text: strings.keyShared, mark: nil) : nil
        }
        guard let info = self.partnerKey(message), let block = self.keyBlock(message.text) else {
            return self.revokedKeyMessage(message, strings: strings)
        }
        let isGroup = LumigramEncryptedGroups.isGroup(message.chat)
        let owner = isGroup ? (message.author ?? message.chat) : message.chat
        let store = LumigramEncryptionStore.shared(account: message.account)
        let current = store.peer(owner).key
        let vouched = current.map { $0.fingerprint != info.fingerprint && self.vouched(block, by: $0.publicKey) } ?? false
        var bubble: LumigramKeyBubble?
        store.update(owner) { entry in
            bubble = LumigramEncryptionRules.receiveKey(&entry, fingerprint: info.fingerprint, publicKey: info.publicKey, messageId: message.id, space: self.idSpace(message.chat), date: message.timestamp, vouchedByCurrent: vouched, autoAccept: true, merge: { stored, incoming in
                return try? LumigramPGP.mergePublic(stored: stored, incoming: incoming)
            })
        }
        switch bubble {
        case let .current(verified)?:
            return LumigramEncryption.Shown(text: verified ? strings.theirKeyVerified : strings.theirKey, mark: nil)
        case .changed?:
            return LumigramEncryption.Shown(text: strings.keyChangedBubble, mark: nil)
        case .switched?:
            // Said once on this device, whatever happens to the key message later; the lock keeps a warning until
            // the user verifies, trusts or goes back.
            Queue.mainQueue().async {
                self.keyChangedToast?(message.account)
            }
            return LumigramEncryption.Shown(text: strings.keySwitchedBubble, mark: nil)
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
        /// Our key message first when it has to go, then the one encrypted message.
        case encrypted([String])
        /// Encrypted it doesn't fit one message: it goes as one encrypted file, shown as text.
        case file
        case refused(String)
    }

    /// Our key message: the marked intro, the fingerprint and the public key, certified by up to three of our earlier
    /// keys so partners who trusted those take it without a warning.
    /// A key made because the old one may have leaked (`LumigramStoredKey.unvouched`) isn't vouched for by the old
    /// keys, so contacts see the change (whoever holds a leaked key could vouch just as well).
    static func keyMessage(_ own: LumigramOwnKeyInfo, strings: LumigramStrings) -> String {
        let certifiers = own.unvouched ? [] : own.older.prefix(3).map(\.secretKey)
        let publicKey = (try? LumigramPGP.shareKey(secretKey: own.secretKey, certifiers: Array(certifiers))) ?? own.info.publicKey
        return "\(strings.keyMessageIntro)\n\(strings.fingerprint): \(lumigramGroupedFingerprint(own.info.fingerprint))\n\n\(publicKey)"
    }

    /// The public keys a message to `chat` is encrypted to (besides ours), nil when one is missing.
    static func recipients(account: Int64, chat: Int64, own: LumigramOwnKeyInfo) -> [String]? {
        if chat == account {
            // Saved Messages: the key in use now, which may be newer than the one they were turned on with.
            return [own.info.publicKey]
        }
        if LumigramEncryptedGroups.isGroup(chat) {
            return LumigramEncryptedGroups.recipients(account: account, group: chat)
        }
        return LumigramEncryptionStore.shared(account: account).peer(chat).key.map { [$0.publicKey] }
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
        case .usable? where LumigramEncryptedGroups.isGroup(chat):
            return strings.groupUnavailableAlert
        case .unusable?, .usable?:
            return strings.ownKeyUnusableAlert
        }
    }

    enum Targets {
        /// The chat doesn't encrypt.
        case unencrypted
        case keys(own: LumigramOwnKeyInfo, recipients: [String])
        case refused(String)
    }

    /// What an encrypted message to `chat` needs: our key and the others' keys, or why it can't be encrypted now.
    static func targets(account: Int64, chat: Int64, strings: LumigramStrings, oneOff: Bool = false) -> Targets {
        switch self.state(account: account, chat: chat) {
        case .off where oneOff:
            // Send Encrypted in a chat that doesn't encrypt: their trusted key and ours, nothing else changes.
            let entry = LumigramEncryptionStore.shared(account: account).peer(chat)
            guard self.isUserChat(chat), let key = entry.key, entry.pending == nil, !entry.lost, !entry.strict || LumigramEncryptionRules.isTrusted(entry) else {
                return .refused(strings.cantEncrypt)
            }
            guard let own = self.ownKey(account: account), own.condition == .usable else {
                return .refused(self.unavailableReason(account: account, chat: chat, strings: strings))
            }
            return .keys(own: own, recipients: chat == account ? [own.info.publicKey] : [key.publicKey])
        case .off:
            return .unencrypted
        case .paused:
            return .refused(strings.encryptionPausedAlert)
        case .unavailable:
            return .refused(self.unavailableReason(account: account, chat: chat, strings: strings))
        case .missingKeys:
            return .refused(strings.membersWithoutKeysAlert)
        case .on:
            break
        }
        guard let own = self.ownKey(account: account), let recipients = self.recipients(account: account, chat: chat, own: own) else {
            return .refused(strings.cantEncrypt)
        }
        return .keys(own: own, recipients: recipients)
    }

    /// Our key message, once per key and chat, before the first message encrypted with a new key of ours.
    static func pendingKeyMessage(_ own: LumigramOwnKeyInfo, account: Int64, chat: Int64, strings: LumigramStrings) -> String? {
        let store = LumigramEncryptionStore.shared(account: account)
        let version = self.keyVersion(own)
        let entry = store.peer(chat)
        guard chat != account, entry.sentOwnKey != version else {
            return nil
        }
        store.update(chat) { $0.sentOwnKey = version }
        return self.keyMessage(own, strings: strings)
    }

    /// What to send for `text` in a chat: the text itself, one encrypted message (preceded by our key message after
    /// our key changed) carrying its formatting, a file when it doesn't fit one message, or nothing and why. Never
    /// several messages.
    static func outgoing(_ text: String, entities: [MessageTextEntity] = [], account: Int64, chat: Int64, strings: LumigramStrings, oneOff: Bool = false) -> Outgoing {
        // Already OpenPGP (a message or a bare public key pasted in): it goes as it is, never wrapped twice.
        if LumigramEncryption.isMessage(text) || LumigramArmor.isKeyBlock(text) {
            return .plain
        }
        switch self.targets(account: account, chat: chat, strings: strings, oneOff: oneOff) {
        case .unencrypted:
            return .plain
        case let .refused(reason):
            return .refused(reason)
        case let .keys(own, recipients):
            let message: String
            do {
                let notations = [LumigramEncryptedEntities.notation(entities, text: text)].compactMap { $0 }
                let encrypted = try LumigramPGP.encrypt(text: text, recipients: recipients, secretKey: own.secretKey, chat: self.chatName(account: account, chat: chat), notations: notations)
                message = encrypted.message
            } catch let error as LumigramPGP.Failure where error.code == .tooLarge {
                return .file
            } catch let error as LumigramPGP.Failure where error.code == .expired || error.code == .revoked {
                return .refused(strings.theirKeyExpiredAlert)
            } catch {
                return .refused(strings.cantEncrypt)
            }
            let keyMessage = self.pendingKeyMessage(own, account: account, chat: chat, strings: strings)
            return .encrypted([keyMessage].compactMap { $0 } + [message])
        }
    }

    final class Details: NSObject {
        let quantumSafe: Bool
        let recipients: [String]
        init(quantumSafe: Bool, recipients: [String]) {
            self.quantumSafe = quantumSafe
            self.recipients = recipients
        }
    }

    private static let detailsCache = NSCache<NSString, Details>()

    /// What Encryption Info says about a decrypted message besides its signature: post-quantum or not, and whom
    /// it was encrypted to.
    static func noteDetails(_ details: Details, text: String) {
        self.detailsCache.setObject(details, forKey: "\(text.hashValue)" as NSString)
    }

    static func details(_ text: String) -> Details? {
        return self.detailsCache.object(forKey: "\(text.hashValue)" as NSString)
    }

    /// Turns encryption on in a chat and sends our key there, unless it went there already and (in a one-to-one
    /// chat) their key is known: then nothing is sent. `force`: Send My Key Again. Saved Messages get no key message:
    /// they are encrypted to our own key.
    static func sendKey(context: AccountContext, peerId: EnginePeer.Id, force: Bool = false) {
        let account = context.account.peerId.toInt64()
        guard let own = self.ownKey(account: account) else {
            return
        }
        let store = LumigramEncryptionStore.shared(account: account)
        let version = self.keyVersion(own)
        if peerId == context.account.peerId {
            store.update(peerId.toInt64()) {
                LumigramEncryptionRules.turnOnOwnChat(&$0, ownFingerprint: version, ownPublicKey: own.info.publicKey)
            }
            return
        }
        let isGroup = LumigramEncryptedGroups.isGroup(peerId.toInt64())
        let alreadySent = !force && LumigramEncryptionRules.turnsOnWithoutSending(store.peer(peerId.toInt64()), ownVersion: version)
        store.update(peerId.toInt64()) {
            if isGroup {
                LumigramEncryptionRules.turnOnGroup(&$0, ownFingerprint: version, strict: LumigramSettings.shared[.encryptionStrictDefault])
            } else {
                LumigramEncryptionRules.turnOn(&$0, ownFingerprint: version, strict: LumigramSettings.shared[.encryptionStrictDefault])
            }
        }
        if isGroup {
            LumigramEncryptedGroups.watch(context: context, group: peerId)
        }
        if alreadySent {
            return
        }
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let text = self.keyMessage(own, strings: strings)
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
    static func createOwnKey(name: String, account: Int64, unvouched: Bool = false, completion: @escaping (Bool) -> Void) {
        Queue.concurrentDefaultQueue().async {
            var saved = false
            if let key = try? LumigramPGP.generate(userId: name) {
                saved = self.setOwnKey(key, account: account, unvouched: unvouched)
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
public func lumigramStart(sharedContext: SharedAccountContext) {
    LumigramEncryptionEngine.start(sharedContext: sharedContext)
    lumigramStartSettingsSync()
    LumigramOnDeviceModel.start(sharedContext: sharedContext)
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

/// A quiet note at the bottom of the screen that goes away on its own.
func lumigramToast(_ context: AccountContext, _ text: String) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    context.sharedContext.presentGlobalController(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: true, action: { _ in return false }), nil)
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

/// The lock, from the chat's top bar, the Privacy screen or a key message: Encrypted or Waiting turns off (their
/// key and trust stay); Not encrypted turns on. Turning on sends our key unless it went there already; when their
/// key isn't known yet that is an invitation, asked once. Without a key on this device the same question creates it.
func lumigramToggleEncryption(context: AccountContext, peerId: EnginePeer.Id, completion: @escaping () -> Void = {}) {
    let account = context.account.peerId.toInt64()
    let chat = peerId.toInt64()
    let store = LumigramEncryptionStore.shared(account: account)
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = LumigramStrings(presentationData.strings)
    let done = {
        if let lock = LumigramEncryptionEngine.lockState(account: account, chat: chat) {
            lumigramToast(context, strings.core.lock(lock))
        }
        completion()
    }
    guard let lock = LumigramEncryptionEngine.lockState(account: account, chat: chat) else {
        return
    }
    if lock != .notEncrypted {
        store.update(chat) { LumigramEncryptionRules.turnOff(&$0) }
        if LumigramEncryptedGroups.isGroup(chat) {
            LumigramEncryptedGroups.stopWatching(account: account, group: chat)
        }
        done()
        return
    }
    if LumigramEncryptedGroups.isGroup(chat), (LumigramEncryptedGroups.members(account: account, group: chat)?.count ?? 0) > LumigramEncryptionRules.maxGroupMembers {
        lumigramAlert(context, strings.groupTooLarge)
        return
    }
    let ownChat = chat == account
    let entry = store.peer(chat)
    // An invitation when nobody's key is known here yet: they get ours and can turn it on from their side.
    let invites = !ownChat && (LumigramEncryptedGroups.isGroup(chat) ? !LumigramEncryptedGroups.anyMemberKey(account: account, group: chat) : entry.key == nil)
    let ask = { (text: String, create: Bool) in
        context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: invites ? strings.invite : strings.turnOn, action: {
                guard create else {
                    LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
                    done()
                    return
                }
                LumigramEncryptionEngine.createOwnKey(context: context) { saved in
                    if saved, LumigramEncryptionEngine.ownKeyCondition(account: account) == .usable {
                        LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
                        done()
                    } else {
                        lumigramAlert(context, strings.createKeyFailed)
                    }
                }
            }),
        ]), on: .root)
    }
    switch LumigramEncryptionEngine.turnOnAction(account: account, chat: chat) {
    case .sendKey?:
        let sendsNothing = LumigramEncryptionEngine.ownKey(account: account).map { LumigramEncryptionRules.turnsOnWithoutSending(entry, ownVersion: LumigramEncryptionEngine.keyVersion($0)) } ?? false
        if (invites || LumigramEncryptedGroups.isGroup(chat)) && !sendsNothing {
            // Our key goes to the chat: an invitation where nobody's key is known, and in a group (up to 200
            // people see its name) always asked first.
            ask(invites ? strings.inviteConfirm : strings.groupKeyConfirm, false)
        } else {
            LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
            done()
        }
    case let .createKey(mayBeSyncing)?:
        let text = ownChat ? strings.createKeyForOwnChat : (invites ? strings.createKeyAndInvite : strings.createKeyAndEncrypt)
        ask(mayBeSyncing ? text + " " + strings.waitForSyncedKey : text, true)
    case nil:
        lumigramAlert(context, LumigramEncryptionEngine.unavailableReason(account: account, chat: chat, strings: strings))
    }
}

/// The send button's menu items for a chat: the one-off opposite of its lock. Send Without Encryption where it
/// encrypts; Send Encrypted where it doesn't but their key is known.
private func lumigramSendMenu(sharedContext: SharedAccountContext, account: Int64, chat: Int64) -> [LumigramSendMenuItem] {
    guard let lock = LumigramEncryptionEngine.lockState(account: account, chat: chat) else {
        return []
    }
    let strings = LumigramStrings(sharedContext.currentPresentationData.with { $0 }.strings)
    let entry = LumigramEncryptionStore.shared(account: account).peer(chat)
    if lock == .encrypted {
        return [LumigramSendMenuItem(title: strings.core.sendWithoutEncrypting, symbol: "lock.open", run: { send in
            LumigramEncryption.confirmUnencryptedSend?(account, chat, send)
        })]
    }
    if lock == .notEncrypted, LumigramEncryptionEngine.isUserChat(chat), chat != account, entry.key != nil, entry.pending == nil, !entry.strict || LumigramEncryptionRules.isTrusted(entry), LumigramEncryptionEngine.ownKeyCondition(account: account) == .usable {
        return [LumigramSendMenuItem(title: strings.sendEncrypted, symbol: "lock", run: { send in
            lumigramOneOffSend(account: account, chat: chat, plain: false, send: send)
        })]
    }
    return []
}

/// The chat whose send runs right now from a one-off choice (main queue only).
private var lumigramOneOffScope: String?

/// Runs the send a one-off choice was made for. Text from the message field takes the choice while this runs
/// (`lumigramOutgoingPieces`); media prepared later takes it at TelegramCore's guard. Any other send clears it.
private func lumigramOneOffSend(account: Int64, chat: Int64, plain: Bool, send: () -> Void) {
    if plain {
        LumigramEncryptedChats.allowPlainOnce(account: account, peerId: chat)
    } else {
        LumigramEncryptedChats.allowEncryptOnce(account: account, peerId: chat)
    }
    lumigramOneOffScope = "\(account):\(chat)"
    send()
    lumigramOneOffScope = nil
}

/// The pieces of a message about to be sent: unchanged, one encrypted message (its formatting inside), or none when
/// it can't be sent safely, in which case an alert says why and the text stays in the field. Text that doesn't fit
/// one encrypted message, and anything for a group (whose members are checked again right before sending), goes on
/// as one piece with its formatting: TelegramCore holds it back and hands it to `LumigramEncryptedSend`.
private var lumigramWaitingToldOnce = Set<String>()

public func lumigramOutgoingPieces(_ pieces: [(text: NSAttributedString, entities: [MessageTextEntity])], context: AccountContext, peerId: EnginePeer.Id?) -> [(text: NSAttributedString, entities: [MessageTextEntity])] {
    let account = context.account.peerId.toInt64()
    guard let peerId, !pieces.isEmpty else {
        return pieces
    }
    let chat = peerId.toInt64()
    // Send Without Encryption applies to the send it was made for, never to a later one; a send that runs later
    // (after a paid-message alert, say) is encrypted then. Send Encrypted goes with the first send after it.
    if lumigramOneOffScope != "\(account):\(chat)" {
        LumigramEncryptedChats.clearPlainOnce(account: account, peerId: chat)
    }
    if LumigramEncryptedChats.takePlainOnceChoice(account: account, peerId: chat) {
        // Exactly these pieces go out as they are, once.
        LumigramEncryptedChats.decide(pieces.map { LumigramEncryptedChats.Outgoing(text: $0.text.string, hasMedia: false, fileName: nil, mimeType: nil) }, .pass, account: account, peerId: chat)
        return pieces
    }
    let oneOff = LumigramEncryptedChats.takeEncryptOnce(account: account, peerId: chat)
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    let (text, entities) = LumigramEncryptedEntities.joined(pieces)
    let whole = [(text: NSAttributedString(string: text), entities: entities)]
    // Waiting for their key sends plain text; the hourglass reads as "pending", so the first such send says so.
    if !oneOff, LumigramEncryptionEngine.isUserChat(chat), LumigramEncryptionEngine.lockState(account: account, chat: chat) == .waiting, lumigramWaitingToldOnce.insert("\(account):\(chat)").inserted {
        lumigramToast(context, strings.notEncryptedYet)
    }
    if LumigramEncryptedGroups.isGroup(chat), LumigramEncryptionEngine.state(account: account, chat: chat) == .on, !LumigramEncryption.isMessage(text) {
        return whole
    }
    switch LumigramEncryptionEngine.outgoing(text, entities: entities, account: account, chat: chat, strings: strings, oneOff: oneOff) {
    case .plain:
        return pieces
    case let .encrypted(texts):
        return texts.map { (text: NSAttributedString(string: $0), entities: []) }
    case .file:
        // TelegramCore holds the text back and hands it over to be sent as a file; a one-off choice goes with
        // exactly this text.
        if oneOff {
            LumigramEncryptedChats.decide([LumigramEncryptedChats.Outgoing(text: text, hasMedia: false, fileName: nil, mimeType: nil)], .encryptOnce, account: account, peerId: chat)
        }
        return whole
    case let .refused(reason):
        lumigramAlert(context, reason)
        return []
    }
}

/// A reply typed into a notification, encrypted like any other message in an encrypted chat, ready for the caller
/// to send and wait for (iOS may suspend the app once it says it's done). When it can't be encrypted it isn't sent,
/// and a notification says so.
public func lumigramQuickReply(_ messages: [EnqueueMessage], account: Account, peerId: EnginePeer.Id) -> Signal<[EnqueueMessage], NoError> {
    let strings = LumigramStrings(languageCode: Locale.preferredLanguages.first ?? "en")
    let notSent = { (reason: String) in
        let content = UNMutableNotificationContent()
        content.title = strings.replyNotSent
        content.body = reason
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lumigram.reply-not-sent.\(peerId.toInt64())", content: content, trigger: nil), withCompletionHandler: nil)
    }
    if LumigramEncryptedGroups.isGroup(peerId.toInt64()), LumigramEncryptedChats.peers(account: account.peerId.toInt64()).contains(peerId.toInt64()) {
        // Groups go through LumigramEncryptedSend like the message field: the member list is read again and posting
        // as someone else is refused.
        return LumigramEncryptedSend.notificationReply(account: account, peerId: peerId, messages: messages, strings: strings)
        |> `catch` { refusal -> Signal<[EnqueueMessage], NoError> in
            notSent(refusal.reason)
            return .single([])
        }
    }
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
        case .file:
            // Too long for one message: sent as an encrypted file like any long message, and waited for.
            return LumigramEncryptedSend.notificationReply(account: account, peerId: peerId, messages: messages, strings: strings)
            |> `catch` { refusal -> Signal<[EnqueueMessage], NoError> in
                notSent(refusal.reason)
                return .single([])
            }
        case let .refused(reason):
            notSent(reason)
        }
    }
    return .single(result)
}

/// Whether the message field should look for link previews: never in an encrypted chat, where fetching one would
/// send the typed link to Telegram's servers.
public func lumigramAllowsLinkPreviews(context: AccountContext, peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return true
    }
    return LumigramEncryptionEngine.state(account: context.account.peerId.toInt64(), chat: peerId.toInt64()) == .off
}

/// Whether the message field sends as "Send Without Formatting": in a chat that encrypts, or for a Send Encrypted
/// choice, where a formatted message would leave as it is.
public func lumigramSendsWithoutFormatting(context: AccountContext, peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return false
    }
    let account = context.account.peerId.toInt64()
    return LumigramEncryptionEngine.state(account: account, chat: peerId.toInt64()) != .off || LumigramEncryptedChats.hasEncryptOnce(account: account, peerId: peerId.toInt64())
}

/// Whether Edit is offered: not for a message shown decrypted (the editor would hold its text, and saving would put
/// it on the server), and not at all in a chat that encrypts, where TelegramCore refuses every edit.
public func lumigramAllowsEditing(_ text: String, account: Int64, chat: Int64, id: Int32) -> Bool {
    return !LumigramEncryptedChats.peers(account: account).contains(chat) && !lumigramIsDecrypted(text, account: account, chat: chat, id: id)
}

/// Whether a message is shown decrypted (see `lumigramIsDecrypted`), for Telegram modules that see LumigramUI only.
public func lumigramIsShownDecrypted(_ text: String, account: Int64, chat: Int64, id: Int32) -> Bool {
    return lumigramIsDecrypted(text, account: account, chat: chat, id: id)
}
