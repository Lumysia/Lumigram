import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import LumigramBase
import LumigramCore
import LumigramPGP
import LumigramText

/// Everything TelegramCore held back on its way into an encrypted chat (see `LumigramEncryptedChats`): captions,
/// photos, videos, files, voice and round messages, stickers and GIFs, locations, contacts, text typed outside the
/// message field. Each is encrypted and sent in its place, in order; if one of them can't be, nothing of the batch
/// is sent and an alert says why. Nothing goes out unencrypted from here.
enum LumigramEncryptedSend {
    struct Refusal: Error {
        let reason: String
    }

    /// The account's context, for sends that start outside a chat (a reply typed into a notification).
    static weak var sharedContext: SharedAccountContext?

    static func send(sharedContext: SharedAccountContext, account: Int64, peerId: Int64, messages: [Any], oneOff: Bool) {
        self.sharedContext = sharedContext
        let enqueued = messages.compactMap { $0 as? EnqueueMessage }
        guard !enqueued.isEmpty else {
            return
        }
        let _ = (sharedContext.activeAccountContexts
        |> take(1)
        |> deliverOnMainQueue).start(next: { _, accounts, _ in
            guard let context = accounts.first(where: { $0.1.account.peerId.toInt64() == account })?.1 else {
                return
            }
            self.send(context: context, peerId: EnginePeer.Id(peerId), messages: enqueued, oneOff: oneOff)
        })
    }

    static func send(context: AccountContext, peerId: EnginePeer.Id, messages: [EnqueueMessage], oneOff: Bool) {
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let _ = (self.prepared(context: context, peerId: peerId, messages: messages, oneOff: oneOff, strings: strings)
        |> deliverOnMainQueue).start(next: { replacements in
            if !replacements.isEmpty {
                let _ = enqueueMessages(account: context.account, peerId: peerId, messages: replacements).start()
                if LumigramEncryptedGroups.isGroup(peerId.toInt64()) {
                    self.tellGroupChanges(context: context, group: peerId, strings: strings)
                }
            }
        }, error: { refusal in
            lumigramAlert(context, refusal.reason)
        })
    }

    /// A reply typed into a notification to an encrypted group: the same checks and encryption, returned for the
    /// caller to send and wait for. Who can read isn't told (nobody sees it), so it's told at the next send instead.
    static func notificationReply(account: Account, peerId: EnginePeer.Id, messages: [EnqueueMessage], strings: LumigramStrings) -> Signal<[EnqueueMessage], Refusal> {
        guard let sharedContext = self.sharedContext else {
            return .fail(Refusal(reason: strings[.cantEncrypt]))
        }
        return sharedContext.activeAccountContexts
        |> take(1)
        |> castError(Refusal.self)
        |> mapToSignal { _, accounts, _ -> Signal<[EnqueueMessage], Refusal> in
            guard let context = accounts.first(where: { $0.1.account.peerId == account.peerId })?.1 else {
                return .fail(Refusal(reason: strings[.cantEncrypt]))
            }
            return self.prepared(context: context, peerId: peerId, messages: messages, oneOff: false, strings: strings)
        }
    }

    /// One message as TelegramCore's guard sees it (`EnqueueMessage`'s hook builds the same).
    static func outgoing(_ message: EnqueueMessage, account: Int64) -> LumigramEncryptedChats.Outgoing? {
        guard case let .message(text, attributes, _, mediaReference, _, _, _, _, _, _) = message else {
            return nil
        }
        let file = mediaReference?.media as? TelegramMediaFile
        return LumigramEncryptedChats.Outgoing(text: text, hasMedia: mediaReference != nil, fileName: file?.fileName, mimeType: file?.mimeType, hasOtherContent: attributes.contains { $0 is RichTextMessageAttribute || $0 is OutgoingChatContextResultMessageAttribute || LumigramEncryptedChats.sendsAsSomeoneElse(sendAs: ($0 as? SendAsMessageAttribute)?.peerId.toInt64(), account: account) })
    }

    /// The messages to send in place of `messages`, each checked and encrypted, or why they can't be. What comes out
    /// is decided for the guard, which then lets it through once and never hands it back.
    private static func prepared(context: AccountContext, peerId: EnginePeer.Id, messages: [EnqueueMessage], oneOff: Bool, strings: LumigramStrings) -> Signal<[EnqueueMessage], Refusal> {
        // A group's members are read again first, and nothing goes out as the group or a channel.
        let ready: Signal<Void, Refusal>
        if LumigramEncryptedGroups.isGroup(peerId.toInt64()) {
            ready = LumigramEncryptedGroups.postsAsSomeoneElse(context: context, group: peerId)
            |> castError(Refusal.self)
            |> mapToSignal { someoneElse -> Signal<Void, Refusal> in
                if someoneElse {
                    return .fail(Refusal(reason: strings[.sentAsGroupRefused]))
                }
                return LumigramEncryptedGroups.refresh(context: context, group: peerId) |> castError(Refusal.self)
            }
        } else {
            ready = .single(Void())
        }
        let account = context.account.peerId.toInt64()
        return ready
        |> mapToSignal { _ -> Signal<[[EnqueueMessage]], Refusal> in
            return combineLatest(messages.map { self.encrypted($0, context: context, peerId: peerId, strings: strings, oneOff: oneOff) })
        }
        |> take(1)
        |> map { parts -> [EnqueueMessage] in
            let replacements = parts.flatMap { $0 }
            LumigramEncryptedChats.decide(replacements.compactMap { self.outgoing($0, account: account) }, .pass, account: account, peerId: peerId.toInt64())
            return replacements
        }
    }

    /// A quiet note when who reads the group changed since the last send: someone new who can't read it (a member
    /// the server added stays visible), or someone who shared a key.
    private static func tellGroupChanges(context: AccountContext, group: EnginePeer.Id, strings: LumigramStrings) {
        let changes = LumigramEncryptedGroups.changesSinceLastSend(account: context.account.peerId.toInt64(), group: group.toInt64())
        let ids = Set(changes.sharedKey + changes.cantRead).map { EnginePeer.Id($0) }
        guard !ids.isEmpty else {
            return
        }
        let _ = (context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        |> deliverOnMainQueue).start(next: { peers in
            let names = { (members: [Int64]) -> String in
                return members.compactMap { peers[EnginePeer.Id($0)].flatMap { $0?.compactDisplayTitle } }.joined(separator: ", ")
            }
            var lines: [String] = []
            if !changes.cantRead.isEmpty {
                lines.append(strings[.cantReadToast, ["names": names(changes.cantRead)]])
            }
            if !changes.sharedKey.isEmpty {
                lines.append(strings[.sharedKeyToast, ["names": names(changes.sharedKey)]])
            }
            lumigramToast(context, lines.joined(separator: "\n"))
        })
    }

    /// Attributes that still apply to the encrypted message; link previews don't, and formatting goes inside it.
    private static func kept(_ attributes: [EngineMessage.Attribute]) -> [EngineMessage.Attribute] {
        var kept = attributes.filter { !($0 is TextEntitiesMessageAttribute) && !($0 is OutgoingContentInfoMessageAttribute) }
        kept.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
        return kept
    }

    private static func encrypted(_ message: EnqueueMessage, context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings, oneOff: Bool) -> Signal<[EnqueueMessage], Refusal> {
        guard case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, _) = message else {
            return .single([message])
        }
        let entities = attributes.compactMap { ($0 as? TextEntitiesMessageAttribute)?.entities }.first ?? []
        // A formatted message, an inline bot's result (posted by the server) or a message as someone else can't be
        // encrypted here: refused, never sent as it is.
        if attributes.contains(where: { $0 is RichTextMessageAttribute || $0 is OutgoingChatContextResultMessageAttribute || LumigramEncryptedChats.sendsAsSomeoneElse(sendAs: ($0 as? SendAsMessageAttribute)?.peerId.toInt64(), account: context.account.peerId.toInt64()) }) {
            return .fail(Refusal(reason: strings[.contentRefused]))
        }
        // A quote would go to the server as plain text: the reply keeps only which message it answers.
        let reply = replyToMessageId.map { EngineMessageReplySubject(messageId: $0.messageId, quote: nil, innerSubject: $0.innerSubject) }
        // The message that stands for this one carries its correlation id: the chat waits for it to show up to run
        // the send animation and close the sheet it was sent from (a picker, the paste preview). The custom emoji
        // files are stored on this device only, where our own copy finds them without a fetch.
        let make = { (text: String, media: AnyMediaReference?, standsForIt: Bool) -> EnqueueMessage in
            return .message(text: text, attributes: self.kept(attributes), inlineStickers: inlineStickers, mediaReference: media, threadId: threadId, replyToMessageId: reply, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: standsForIt ? correlationId : nil, bubbleUpEmojiOrStickersets: [])
        }
        let account = context.account.peerId.toInt64()
        // `entities` belong to the message's own text; a location's or contact's text has none.
        let texts = { (text: String, entities: [MessageTextEntity], standsForIt: Bool) -> Signal<[EnqueueMessage], Refusal> in
            if text.isEmpty {
                return .single([])
            }
            switch LumigramEncryptionEngine.outgoing(text, entities: entities, account: account, chat: peerId.toInt64(), strings: strings, oneOff: oneOff) {
            case .plain:
                return .single([make(text, nil, standsForIt)])
            case let .encrypted(texts):
                return .single(texts.enumerated().map { make($1, nil, standsForIt && $0 == texts.count - 1) })
            case .file:
                return LumigramEncryptedMedia.encrypt(context: context, peerId: peerId, text: text, entities: entities, strings: strings, oneOff: oneOff)
                |> map { encrypted -> [EnqueueMessage] in
                    let keyMessages = encrypted.keyMessage.map { [make($0, nil, false)] } ?? []
                    return keyMessages + [make("", .standalone(media: encrypted.file), standsForIt)]
                }
            case let .refused(reason):
                return .fail(Refusal(reason: reason))
            }
        }
        guard let mediaReference else {
            return texts(text, entities, true)
        }
        let media = mediaReference.media
        if let file = media as? TelegramMediaFile, LumigramArmor.isFile(name: file.fileName, mimeType: file.mimeType), self.isEncryptedContainer(file, context: context) {
            // OpenPGP already (checked by its content, not its name): the file goes as it is, and a caption as its
            // own encrypted message after it. Anything else named .pgp/.gpg/.asc is encrypted like any file.
            return texts(text, entities, false) |> map { captions in [make("", mediaReference, true)] + captions }
        }
        if let map = media as? TelegramMediaMap {
            if map.liveBroadcastingTimeout != nil {
                return .fail(Refusal(reason: strings[.liveLocationRefused]))
            }
            return texts(self.locationText(map, caption: text), [], true)
        }
        if let contact = media as? TelegramMediaContact {
            return texts(self.contactText(contact, caption: text), [], true)
        }
        // A timer or view-once can't be kept: the receiving Lumigram shows its own decrypted copy.
        if (media is TelegramMediaImage || media is TelegramMediaFile) && !attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute }) {
            return LumigramEncryptedMedia.encrypt(context: context, peerId: peerId, media: mediaReference, caption: text, entities: entities, strings: strings, oneOff: oneOff)
            |> map { encrypted -> [EnqueueMessage] in
                let keyMessages = encrypted.keyMessage.map { [make($0, nil, false)] } ?? []
                return keyMessages + [make("", .standalone(media: encrypted.file), true)]
            }
        }
        return .fail(Refusal(reason: strings[.cantEncryptThis]))
    }

    /// Whether a file on this device starts like an encrypted OpenPGP message; false when it can't be read here.
    private static func isEncryptedContainer(_ file: TelegramMediaFile, context: AccountContext) -> Bool {
        guard let path = context.account.postbox.mediaBox.completedResourcePath(file.resource), let handle = FileHandle(forReadingAtPath: path) else {
            return false
        }
        defer {
            try? handle.close()
        }
        return LumigramArmor.isEncryptedContainer(handle.readData(ofLength: 64))
    }

    private static func locationText(_ map: TelegramMediaMap, caption: String) -> String {
        let coordinates = String(format: "%.6f, %.6f", map.latitude, map.longitude)
        var lines = ["📍 " + (map.venue?.title ?? coordinates)]
        if let address = map.venue?.address, !address.isEmpty {
            lines.append(address)
        }
        lines.append("https://maps.apple.com/?ll=\(String(format: "%.6f,%.6f", map.latitude, map.longitude))")
        if !caption.isEmpty {
            lines.append(caption)
        }
        return lines.joined(separator: "\n")
    }

    private static func contactText(_ contact: TelegramMediaContact, caption: String) -> String {
        let name = [contact.firstName, contact.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        var lines = ["👤 " + name, contact.phoneNumber]
        if !caption.isEmpty {
            lines.append(caption)
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
