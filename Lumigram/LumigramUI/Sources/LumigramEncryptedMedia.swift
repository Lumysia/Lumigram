import Foundation
import UniformTypeIdentifiers
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import PresentationDataUtils
import OverlayStatusController
import TelegramUIPreferences
import LumigramBase
import LumigramCore
import LumigramPGP
import LumigramText

/// What an encrypted media file is, besides its bytes. It travels in a notation of the file's signature, inside the
/// encryption, so Telegram's servers see one file named `encrypted.pgp` and nothing about what it holds.
/// Encrypted photos, videos, files, voice and round messages, stickers and GIFs.
///
/// Sending: the media's bytes become an OpenPGP file (signed, encrypted to every recipient and to us) that any
/// OpenPGP app opens; its name, kind and caption ride in signature notations; it goes as a document with no
/// thumbnail. Receiving: in an encrypted chat a file near the screen is fetched and decrypted on its own when
/// Telegram's automatic download would fetch it (up to `autoSize`, any size once downloaded), else on a tap, as a
/// stream, into Telegram's media storage on this device; from then on the message is shown with the decrypted media
/// in place of the file, so the photo, the player and the gallery work as usual. Nothing decrypted is shown before
/// the whole file passed its integrity check, and the decrypted copies go when the key, the chat's encryption or the
/// account does.
enum LumigramEncryptedMedia {
    static let mediaNotation = "media@lumigram.lumysia.net"
    static let captionNotation = "caption@lumigram.lumysia.net"
    static let chatNotation = "chat@lumigram.lumysia.net"
    static let fileNameNotation = "filename@lumigram.lumysia.net"
    /// Encrypted media up to this size is fetched and opened without a tap, as Telegram does for photos.
    static let autoSize: Int64 = 50 * 1024 * 1024

    /// What is stored beside the decrypted bytes, to show them again after a restart.
    struct Record: Codable, Equatable {
        var details: LumigramMediaDetails
        var name: String
        var caption: String
        var size: Int64
        /// Signed by the author's key (or ours, for our own messages).
        var trusted: Bool
        /// Encrypted only to post-quantum keys.
        var quantumSafe: Bool?
        /// Whom it was encrypted to (fingerprints the signature names).
        var recipients: [String]?
        /// The text of a `.text` file, shown as the message's text.
        var text: String?
        /// The fingerprint of the key that signed it (verified), so its mark follows that key's state later.
        var signer: String?
        /// The signature named another chat: written there and sent on here.
        var resent: Bool?
        /// The formatting of `text` or of the caption, as carried (`LumigramTextEntity`), shown only while the signer
        /// is the author's key.
        var entities: String?
    }

    /// The longest text shown as a text bubble; a longer one shows as a file.
    static let maxText: Int64 = 64 * 1024

    private enum State {
        case working
        case failed(String)
        case ready(Record)
    }

    private static let lock = NSLock()
    private static var states: [String: State] = [:]
    private static var requested = Set<String>()
    private static var marks: [String: Bool] = [:]
    private static var shownRecords: [String: Record] = [:]
    /// Where the decrypted bytes of a shown message are (the `data` of `ids`), by `messageName`.
    private static var shownCopies: [String: Int64] = [:]
    private static var shownIds = Set<EngineMedia.Id>()
    private static let queue = Queue(name: "lumigram.encrypted-media")
    /// The `name` of each file whose decryption just ended, either way.
    private static let settled = ValuePipe<String>()

    /// Our own message while it is being sent, by `sendingName`: its encrypted file then, and the id it was last
    /// shown under (see `sent`).
    private struct Sending {
        var key: String
        var fileId: EngineMedia.Id
        var size: Int64?
        var id: EngineMessage.Id
    }

    private static var sending: [String: Sending] = [:]
    private static let sendingNamespaces: Set<Int32> = [Namespaces.Message.Local, Namespaces.Message.ScheduledLocal, Namespaces.Message.QuickReplyLocal]

    // MARK: Sending

    /// The bytes to encrypt and what the recipient needs to show them.
    private static func source(_ media: EngineRawMedia) -> (resource: EngineRawMediaResource, details: LumigramMediaDetails, name: String)? {
        if let image = media as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) {
            let details = LumigramMediaDetails(kind: .photo, mimeType: "image/jpeg", width: Int(largest.dimensions.width), height: Int(largest.dimensions.height))
            return (largest.resource, details, "photo.jpg")
        }
        guard let file = media as? TelegramMediaFile else {
            return nil
        }
        var details = LumigramMediaDetails(kind: .file, mimeType: file.mimeType)
        var sticker = false, roundVideo = false, video = false, voice = false, audio = false, animated = false
        for attribute in file.attributes {
            switch attribute {
            case let .Video(duration, size, flags, _, _, _):
                video = true
                roundVideo = flags.contains(.instantRoundVideo)
                details.width = Int(size.width)
                details.height = Int(size.height)
                details.duration = duration
            case let .Audio(isVoice, duration, title, performer, waveform):
                voice = isVoice
                audio = !isVoice
                details.duration = Double(duration)
                details.title = title
                details.performer = performer
                details.waveform = waveform?.base64EncodedString()
            case let .ImageSize(size):
                details.width = Int(size.width)
                details.height = Int(size.height)
            case let .Sticker(displayText, _, _):
                sticker = true
                details.emoji = displayText
            case .Animated:
                animated = true
            default:
                break
            }
        }
        details.kind = LumigramMediaDetails.kind(sticker: sticker, roundVideo: roundVideo, video: video, voice: voice, audio: audio, animated: animated)
        let fallback: String
        switch details.kind {
        case .voice:
            fallback = "voice.ogg"
        case .round, .video, .gif:
            fallback = "video.mp4"
        default:
            fallback = "file"
        }
        return (file.resource, details, file.fileName ?? fallback)
    }

    /// The local file holding `resource`, fetched (or prepared, for a video being converted) if needed.
    private static func localPath(context: AccountContext, peerId: EnginePeer.Id, reference: MediaResourceReference) -> Signal<String, NoError> {
        let mediaBox = context.account.postbox.mediaBox
        return Signal { subscriber in
            let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(peerId), userContentType: .file, reference: reference).start()
            let data = (mediaBox.resourceData(reference.resource, option: .complete(waitUntilFetchStatus: false))
            |> filter { $0.complete }
            |> take(1)).start(next: { data in
                subscriber.putNext(data.path)
                subscriber.putCompletion()
            })
            return ActionDisposable {
                fetch.dispose()
                data.dispose()
            }
        }
    }

    /// A text that doesn't fit one encrypted message, as one encrypted file the chat shows as text (with its
    /// formatting), and our key message if it has to go first.
    static func encrypt(context: AccountContext, peerId: EnginePeer.Id, text: String, entities: [MessageTextEntity], strings: LumigramStrings, oneOff: Bool) -> Signal<(file: TelegramMediaFile, keyMessage: String?), LumigramEncryptedSend.Refusal> {
        let directory = NSTemporaryDirectory() + "lumigram-\(UUID().uuidString)"
        let path = directory + "/message.txt"
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: [.atomic, .completeFileProtection])
        } catch {
            return .fail(LumigramEncryptedSend.Refusal(reason: strings[.cantEncrypt]))
        }
        let details = LumigramMediaDetails(kind: .text, mimeType: "text/plain")
        return self.seal(context: context, peerId: peerId, input: .single(path), details: details, name: "message.txt", caption: "", formatting: LumigramEncryptedEntities.notation(entities, text: text), strings: strings, oneOff: oneOff)
        |> afterDisposed {
            try? FileManager.default.removeItem(atPath: directory)
        }
    }

    /// `media` as an encrypted file ready to send, its caption with its formatting, and our key message if it has to
    /// go first.
    static func encrypt(context: AccountContext, peerId: EnginePeer.Id, media: AnyMediaReference, caption: String, entities: [MessageTextEntity], strings: LumigramStrings, oneOff: Bool) -> Signal<(file: TelegramMediaFile, keyMessage: String?), LumigramEncryptedSend.Refusal> {
        guard let (resource, details, name) = self.source(media.media) else {
            return .fail(LumigramEncryptedSend.Refusal(reason: strings[.cantEncryptThis]))
        }
        let input = self.localPath(context: context, peerId: peerId, reference: media.resourceReference(resource))
        return self.seal(context: context, peerId: peerId, input: input, details: details, name: name, caption: caption, formatting: LumigramEncryptedEntities.notation(entities, text: caption), strings: strings, oneOff: oneOff)
    }

    /// The file at `input` encrypted to the chat's keys, with what the recipient needs to show it. `formatting`: that
    /// of the text or the caption.
    private static func seal(context: AccountContext, peerId: EnginePeer.Id, input: Signal<String, NoError>, details: LumigramMediaDetails, name: String, caption: String, formatting: LumigramPGP.Notation?, strings: LumigramStrings, oneOff: Bool) -> Signal<(file: TelegramMediaFile, keyMessage: String?), LumigramEncryptedSend.Refusal> {
        let account = context.account.peerId.toInt64()
        let chat = peerId.toInt64()
        let targets = LumigramEncryptionEngine.targets(account: account, chat: chat, strings: strings, oneOff: oneOff)
        guard case let .keys(own, recipients) = targets else {
            if case let .refused(reason) = targets {
                return .fail(LumigramEncryptedSend.Refusal(reason: reason))
            }
            return .fail(LumigramEncryptedSend.Refusal(reason: strings[.cantEncrypt]))
        }
        guard let detailsJSON = try? String(data: JSONEncoder().encode(details), encoding: .utf8) else {
            return .fail(LumigramEncryptedSend.Refusal(reason: strings[.cantEncryptThis]))
        }
        let mediaBox = context.account.postbox.mediaBox
        return input
        |> castError(LumigramEncryptedSend.Refusal.self)
        |> mapToSignal { path -> Signal<(file: TelegramMediaFile, keyMessage: String?), LumigramEncryptedSend.Refusal> in
            return Signal { subscriber in
                self.queue.async {
                    var input = path
                    if (details.kind == .photo || details.kind == .file) && LumigramSettings.shared[.stripFileMetadata], let stripped = LumigramMetadata.strippedCopy(ofImageAt: path) {
                        input = stripped
                    }
                    var notations = [
                        LumigramPGP.Notation(name: self.mediaNotation, value: detailsJSON),
                        LumigramPGP.Notation(name: self.fileNameNotation, value: name),
                    ]
                    if !caption.isEmpty {
                        notations.append(LumigramPGP.Notation(name: self.captionNotation, value: caption))
                    }
                    if let formatting {
                        notations.append(formatting)
                    }
                    let output = NSTemporaryDirectory() + "lumigram-\(UUID().uuidString).pgp"
                    defer {
                        if input != path {
                            try? FileManager.default.removeItem(atPath: input)
                        }
                    }
                    let failed = { (reason: String) in
                        try? FileManager.default.removeItem(atPath: output)
                        subscriber.putError(LumigramEncryptedSend.Refusal(reason: reason))
                    }
                    do {
                        let written = LumigramPGP.Notation(name: self.chatNotation, value: LumigramEncryptionEngine.chatName(account: account, chat: chat))
                        try LumigramPGP.encryptFile(input: input, output: output, recipients: recipients, secretKey: own.secretKey, notations: notations + [written])
                    } catch let error as LumigramPGP.Failure where error.code == .expired || error.code == .revoked {
                        failed(strings[.theirKeyExpiredAlert])
                        return
                    } catch let error as LumigramPGP.Failure where error.code == .tooLarge {
                        failed(strings[.fileTooLarge])
                        return
                    } catch {
                        failed(strings[.cantEncrypt])
                        return
                    }
                    let size = ((try? FileManager.default.attributesOfItem(atPath: output))?[.size] as? NSNumber)?.int64Value ?? 0
                    let encrypted = LocalFileMediaResource(fileId: Int64.random(in: 1 ... Int64.max), size: size)
                    mediaBox.moveResourceData(encrypted.id, fromTempPath: output)
                    let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: 1 ... Int64.max)), partialReference: nil, resource: encrypted, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pgp-encrypted", size: size, attributes: [.FileName(fileName: LumigramEncryption.mediaFileName)], alternativeRepresentations: [])
                    let keyMessage = LumigramEncryptionEngine.pendingKeyMessage(own, account: account, chat: chat, strings: strings)
                    subscriber.putNext((file, keyMessage))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    // MARK: Showing

    private static func name(_ account: Int64, _ fileId: EngineMedia.Id) -> String {
        return "\(account):\(fileId.namespace):\(fileId.id)"
    }

    private static func messageName(_ account: Int64, _ chat: Int64, _ id: Int32) -> String {
        return "\(account):\(chat):\(id)"
    }

    /// Where the decrypted bytes and their record are kept in Telegram's media storage: ids made from the encrypted
    /// file's, the same on every launch.
    private static func ids(_ fileId: EngineMedia.Id) -> (data: Int64, record: Int64) {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "lumigram-decrypted:\(fileId.namespace):\(fileId.id)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        let data = Int64(bitPattern: hash & 0x7fff_ffff_ffff_fffe)
        return (data, data + 1)
    }

    private static func encryptedFile(_ message: EngineRawMessage) -> TelegramMediaFile? {
        // A backup holds sessions: it is opened only by Restore, never decrypted into the chat's media.
        guard message.media.count == 1, let file = message.media.first as? TelegramMediaFile, LumigramArmor.isFile(name: file.fileName, mimeType: file.mimeType), !(file.fileName.map(LumigramBackups.isBackup) ?? false) else {
            return nil
        }
        return file
    }

    private static func state(_ key: String) -> State? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.states[key]
    }

    private static func setState(_ key: String, _ state: State?) {
        self.lock.lock()
        self.states[key] = state
        self.lock.unlock()
        switch state {
        case .ready?, .failed?:
            self.settled.putNext(key)
        case .working?, nil:
            break
        }
    }

    private static func loadRecord(_ telegramAccount: Account, id: Int64) -> Record? {
        guard let path = telegramAccount.postbox.mediaBox.completedResourcePath(id: LocalFileMediaResource(fileId: id).id), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return nil
        }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    /// The message as it is shown: with the decrypted media in place of an encrypted file, once there is one. Starts
    /// decrypting when it should and isn't yet.
    static func shownMessage(_ message: EngineRawMessage, context: AccountContext) -> EngineRawMessage {
        guard let file = self.encryptedFile(message), LumigramEncryptionEngine.isEncryptableChat(message.id.peerId.toInt64()) else {
            return message
        }
        let account = context.account.peerId.toInt64()
        let key = self.name(account, file.fileId)
        let ids = self.ids(file.fileId)
        if let shown = self.sent(message, file: file, key: key, context: context) {
            return shown
        }
        let mediaBox = context.account.postbox.mediaBox
        let decryptedExists = mediaBox.completedResourcePath(id: LocalFileMediaResource(fileId: ids.data).id) != nil
        switch self.state(key) {
        case let .ready(record)?:
            if decryptedExists {
                return self.substituted(message, account: account, record: record, ids: ids)
            }
            // The decrypted copy was cleared with the cache: decrypt it again.
            self.setState(key, nil)
        case .working?, .failed?:
            return message
        case nil:
            if decryptedExists, let record = self.loadRecord(context.account, id: ids.record) {
                Logger.shared.log("Lumigram", "decrypted file kept from before as \(record.details.kind.rawValue) \(record.details.mimeType)")
                self.setState(key, .ready(record))
                return self.substituted(message, account: account, record: record, ids: ids)
            }
        }
        // Without a tap, decrypting starts only for files near the screen (`nearScreen`).
        self.lock.lock()
        let asked = self.requested.contains(key)
        self.lock.unlock()
        if asked {
            self.start(message, file: file, context: context)
        }
        return message
    }

    private static func sendingName(_ account: Int64, _ message: EngineRawMessage) -> String {
        return "\(account):\(message.stableId)"
    }

    /// Our own message, once sent, has the server's id and the server's copy of its encrypted file, which Telegram
    /// moved there from the file decrypted (or being decrypted) for it while it was sent. It shows what it showed then
    /// at once (`LumigramEncryptionRules.sentCopy`), keeping its row's kind. `nil`: show it as usual.
    private static func sent(_ message: EngineRawMessage, file: TelegramMediaFile, key: String, context: AccountContext) -> EngineRawMessage? {
        if message.flags.contains(.Incoming) {
            return nil
        }
        let account = context.account.peerId.toInt64()
        let name = self.sendingName(account, message)
        self.lock.lock()
        if self.sendingNamespaces.contains(message.id.namespace) {
            self.sending[name] = Sending(key: key, fileId: file.fileId, size: file.size, id: message.id)
            self.lock.unlock()
            return nil
        }
        guard self.states[key] == nil, let then = self.sending[name] else {
            self.lock.unlock()
            return nil
        }
        let earlierState = self.states[then.key]
        self.lock.unlock()

        let mediaBox = context.account.postbox.mediaBox
        let thenIds = self.ids(then.fileId)
        let earlier: LumigramEncryptionRules.Decryption
        switch earlierState {
        case nil:
            earlier = .notStarted
        case .working?:
            earlier = .working
        case .failed?:
            earlier = .failed
        case .ready?:
            earlier = .done(copyKept: mediaBox.completedResourcePath(id: LocalFileMediaResource(fileId: thenIds.data).id) != nil)
        }
        let decision = LumigramEncryptionRules.sentCopy(wasBeingSent: self.sendingNamespaces.contains(then.id.namespace), sameId: then.id == message.id, sizeThen: then.size, sizeNow: file.size, earlier: earlier)
        Logger.shared.log("Lumigram", "sent file: decrypted before \(earlier), now \(decision.map { "\($0)" } ?? "as any file")")

        self.lock.lock()
        guard self.sending[name]?.key == then.key, self.states[key] == nil else {
            // Taken over meanwhile by another place showing it.
            self.lock.unlock()
            return nil
        }
        switch decision {
        case nil:
            self.sending[name] = nil
            self.lock.unlock()
            return nil
        case .wait?:
            // `start` shows it again under this id when it ends.
            self.sending[name]?.id = message.id
            self.lock.unlock()
            return message
        case .decrypt?:
            self.sending[name] = nil
            self.lock.unlock()
            self.start(message, file: file, context: context)
            return message
        case .takeOver?:
            guard case let .ready(record)? = self.states[then.key], let recordData = try? JSONEncoder().encode(record) else {
                self.sending[name] = nil
                self.lock.unlock()
                return nil
            }
            let ids = self.ids(file.fileId)
            mediaBox.moveResourceData(from: LocalFileMediaResource(fileId: thenIds.data).id, to: LocalFileMediaResource(fileId: ids.data).id, synchronous: true)
            mediaBox.storeResourceData(LocalFileMediaResource(fileId: ids.record).id, data: recordData, synchronous: true)
            self.sending[name] = nil
            self.states[then.key] = nil
            self.states[key] = .ready(record)
            self.lock.unlock()
            self.settled.putNext(key)
            self.remember(account: account, chat: message.id.peerId.toInt64(), id: ids.data, message: message.id.id, replacing: thenIds.data)
            self.removeCopies([thenIds.data], telegramAccount: context.account)
            return self.substituted(message, account: account, record: record, ids: ids)
        }
    }

    /// The id `message` is shown under now: sending gives it another (see `sent`).
    private static func currentId(_ message: EngineRawMessage, key: String, account: Int64) -> EngineMessage.Id {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let entry = self.sending[self.sendingName(account, message)], entry.key == key else {
            return message.id
        }
        return entry.id
    }

    /// Whether our sent message waits for the decryption started while it was being sent (see `sent`).
    private static func waitsForSentCopy(_ message: EngineRawMessage, key: String, account: Int64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let entry = self.sending[self.sendingName(account, message)], entry.key != key, entry.id == message.id, case .working? = self.states[entry.key] else {
            return false
        }
        return true
    }

    /// Files being watched until they are downloaded by hand, by `name`; only while near the screen.
    private static var watched: [String: Disposable] = [:]

    /// Decrypts the encrypted files of messages near the screen that fit Telegram's automatic download limits here
    /// (`autoDownloadLimits` for the message's author) or are on this device already; the rest wait for a tap, or for
    /// the file to be downloaded by hand.
    static func nearScreen(_ messages: [EngineRawMessage], context: AccountContext, autoDownloadLimits: (EngineRawMessage) -> [Int64]) {
        let account = context.account.peerId.toInt64()
        let mediaBox = context.account.postbox.mediaBox
        var near = Set<String>()
        var starts: [(EngineRawMessage, TelegramMediaFile)] = []
        var watch: [(String, EngineRawMessage, TelegramMediaFile)] = []
        for message in messages {
            guard let file = self.encryptedFile(message), LumigramEncryptionEngine.isEncryptableChat(message.id.peerId.toInt64()) else {
                continue
            }
            let key = self.name(account, file.fileId)
            if self.state(key) != nil || self.waitsForSentCopy(message, key: key, account: account) {
                continue
            }
            let chatEncrypts = LumigramEncryptionEngine.state(account: account, chat: message.id.peerId.toInt64()) != .off
            let ours = !message.flags.contains(.Incoming) && file.fileName == LumigramEncryption.mediaFileName
            if !chatEncrypts && !ours {
                continue
            }
            let downloaded = mediaBox.completedResourcePath(file.resource) != nil
            if LumigramEncryptionRules.decryptsWithoutTap(chatEncrypts: chatEncrypts, ours: ours, downloaded: downloaded, autoDownloadLimits: autoDownloadLimits(message), size: file.size, limit: self.autoSize) {
                starts.append((message, file))
            } else {
                near.insert(key)
                watch.append((key, message, file))
            }
        }
        var stopped: [Disposable] = []
        self.lock.lock()
        for (key, disposable) in self.watched where key.hasPrefix("\(account):") && !near.contains(key) {
            self.watched[key] = nil
            stopped.append(disposable)
        }
        let newWatch = watch.filter { self.watched[$0.0] == nil }
        let disposables = newWatch.map { _ in MetaDisposable() }
        for (index, item) in newWatch.enumerated() {
            self.watched[item.0] = disposables[index]
        }
        self.lock.unlock()
        stopped.forEach { $0.dispose() }
        for (message, file) in starts {
            self.start(message, file: file, context: context)
        }
        // A file downloaded by tapping it is decrypted once it is here.
        for (index, (key, message, file)) in newWatch.enumerated() {
            disposables[index].set((mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: false))
            |> filter { $0.complete }
            |> take(1)
            |> deliverOn(self.queue)).start(next: { _ in
                self.lock.lock()
                let current = self.watched.removeValue(forKey: key)
                self.lock.unlock()
                if current != nil {
                    self.start(message, file: file, context: context)
                }
            }))
        }
    }

    /// Who signed the file shown in `message`, by the key that signed it now: it follows Trust, a key change or
    /// Forget, which redraws the message (records from before `signer` was kept use what was known when it was
    /// decrypted).
    static func signer(_ record: Record, message: EngineRawMessage, account: Int64) -> LumigramEncryptionEngine.Signer {
        let shown = LumigramEncryption.Message(text: "", account: account, chat: message.id.peerId.toInt64(), author: message.author?.id.toInt64(), incoming: message.flags.contains(.Incoming), trustedSender: true, stableId: message.stableId, id: message.id.id, origin: LumigramEncryptionEngine.origin(message))
        LumigramShownMessages.shared.note(account: account, chat: shown.chat, id: shown.id, author: shown.incoming ? shown.author : account)
        let senders = LumigramEncryptionEngine.senders(for: shown)
        let key = record.signer.flatMap(senders.match)
        if case .forwarded = shown.origin {
            return LumigramEncryptionEngine.forwardedSigner(key, senders: senders)
        }
        if !shown.incoming {
            return key == .theirs ? .own : .forwardedUnchecked
        }
        guard record.signer != nil else {
            return record.trusted ? .partner : .other
        }
        switch key {
        case .theirs?:
            return record.resent == true ? .readdressed : .partner
        case .newKey?:
            return .newKey
        case .notTrusted?:
            return .notTrusted
        case nil:
            return .other
        }
    }

    private static func substituted(_ message: EngineRawMessage, account: Int64, record stored: Record, ids: (data: Int64, record: Int64)) -> EngineRawMessage {
        var attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) }
        let signer = self.signer(stored, message: message, account: account)
        let trusted = signer.isTrusted
        var record = stored
        record.details = stored.details.validated(signedByAuthor: trusted)
        if record.details.kind != stored.details.kind {
            Logger.shared.log("Lumigram", "decrypted \(stored.details.kind.rawValue) shown as \(record.details.kind.rawValue), signer \(signer)")
        }
        if trusted, let value = stored.entities {
            let entities = LumigramEncryptedEntities.entities(value, text: record.details.kind == .text ? record.text ?? "" : record.caption)
            if !entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: entities))
            }
        }
        let name = self.messageName(account, message.id.peerId.toInt64(), message.id.id)
        LumigramEncryptionSearch.add(account: account, chat: message.id.peerId.toInt64(), id: message.id.id, timestamp: message.timestamp, version: ids.data, text: record.details.searchText(name: record.name, caption: record.caption, text: record.text))
        if record.details.kind == .text, let text = record.text {
            self.lock.lock()
            self.marks[name] = trusted
            self.shownRecords[name] = record
            self.shownCopies[name] = ids.data
            self.lock.unlock()
            return message.withUpdatedMedia([]).withUpdatedText(text).withUpdatedAttributes(attributes)
        }
        let media = self.media(record, id: ids.data)
        self.lock.lock()
        self.marks[name] = trusted
        self.shownRecords[name] = record
        self.shownCopies[name] = ids.data
        self.shownIds.insert(media.id ?? EngineMedia.Id(namespace: 0, id: 0))
        self.lock.unlock()
        return message.withUpdatedMedia([media]).withUpdatedText(record.caption).withUpdatedAttributes(attributes)
    }

    /// The message as a list of files shows it (a chat's shared files, search results, downloads): the decrypted
    /// media in place of the encrypted file, and a long text, which the chat shows as text, as its text file. A file
    /// not decrypted on this device is named as one, not by its name on the server.
    static func listedMessage(_ message: EngineRawMessage, context: AccountContext) -> EngineRawMessage {
        let shown = self.shownMessage(message, context: context)
        if let file = self.encryptedFile(shown) {
            guard LumigramArmor.isLumigramFile(name: file.fileName, mimeType: file.mimeType) else {
                return shown
            }
            return shown.withUpdatedMedia([file.withUpdatedAttributes([.FileName(fileName: self.listedName(context))])])
        }
        return self.withTextFile(shown, account: context.account.peerId.toInt64()) ?? shown
    }

    /// What lists call a file Lumigram encrypted that isn't decrypted on this device.
    private static func listedName(_ context: AccountContext) -> String {
        return LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)[.encryptedFile]
    }

    /// A shown message whose decrypted long text the chat shows as text, with that text as its file. `nil`: it isn't
    /// one.
    private static func withTextFile(_ message: EngineRawMessage, account: Int64) -> EngineRawMessage? {
        guard message.media.isEmpty else {
            return nil
        }
        let name = self.messageName(account, message.id.peerId.toInt64(), message.id.id)
        self.lock.lock()
        let record = self.shownRecords[name]
        let copy = self.shownCopies[name]
        self.lock.unlock()
        guard let record, let copy, record.details.kind == .text else {
            return nil
        }
        return message.withUpdatedMedia([self.media(record, id: copy)]).withUpdatedText("")
    }

    // MARK: Opening

    /// How a message's media opens, from any screen (`lumigramOpenChatMessage`).
    enum Opening {
        /// Nothing of Lumigram's: Telegram opens it as it is.
        case asIs
        /// What the chat shows in place of the encrypted file: the decrypted media, or a long text as its text file.
        case shown(EngineRawMessage)
        /// A file Lumigram encrypted, not decrypted on this device yet.
        case needsDecrypting
    }

    /// `message` as the chat shows it (`lumigramShownMessage`), opened (`LumigramEncryptionRules.opening`).
    static func opening(_ message: EngineRawMessage, context: AccountContext) -> Opening {
        let shown: EngineRawMessage? = self.isDecryptedMedia(message) ? message : self.withTextFile(message, account: context.account.peerId.toInt64())
        let file = self.encryptedFile(message)
        switch LumigramEncryptionRules.opening(shownDecrypted: shown != nil, encryptedFile: file.map { (name: $0.fileName, mimeType: $0.mimeType) }, listedName: self.listedName(context), encryptableChat: LumigramEncryptionEngine.isEncryptableChat(message.id.peerId.toInt64())) {
        case .shown:
            return shown.map { .shown($0) } ?? .asIs
        case .decryptFirst:
            return .needsDecrypting
        case .asIs:
            return .asIs
        }
    }

    /// Decrypts the encrypted file in `message` because it is being opened, as Decrypt does. Ends with `nil` once it
    /// is decrypted, or the reason it couldn't be (`LumigramStrings.notDecrypted`).
    static func decryptForOpening(_ message: EngineRawMessage, context: AccountContext) -> Signal<String?, NoError> {
        guard let file = self.encryptedFile(message) else {
            return .single("internal")
        }
        let key = self.name(context.account.peerId.toInt64(), file.fileId)
        return Signal { subscriber in
            let report = { () -> Void in
                switch self.state(key) {
                case .ready?:
                    subscriber.putNext(nil)
                case let .failed(code)?:
                    subscriber.putNext(code)
                case .working?, nil:
                    return
                }
                subscriber.putCompletion()
            }
            let ended = (self.settled.signal() |> filter { $0 == key }).start(next: { _ in
                report()
            })
            self.decryptNow(message, context: context)
            // A file decrypted already has nothing left to wait for.
            report()
            return ended
        }
    }

    /// Whether the message is a file Lumigram encrypted: only the chat it went to can read it.
    static func isLumigramFile(_ message: EngineRawMessage) -> Bool {
        return self.encryptedFile(message).map { LumigramArmor.isLumigramFile(name: $0.fileName, mimeType: $0.mimeType) } ?? false
    }

    /// What a reply to an encrypted file shows: a long text's text, a caption, or what kind of media it is.
    static func replyText(account: Int64, chat: Int64, id: Int32) -> String? {
        self.lock.lock()
        let record = self.shownRecords[self.messageName(account, chat, id)]
        self.lock.unlock()
        guard let record else {
            return nil
        }
        if let text = record.text {
            return text
        }
        if !record.caption.isEmpty {
            return record.caption
        }
        switch record.details.kind {
        case .photo:
            return "🖼"
        case .video, .round, .gif:
            return "📹"
        case .voice:
            return "🎤"
        case .audio:
            return "🎵 " + (record.details.title ?? record.name)
        case .sticker:
            return record.details.emoji ?? "🖼"
        case .file, .text:
            return "📎 " + record.name
        }
    }

    /// The decrypted record of an encrypted file shown in `message`, for the message menu.
    static func record(_ message: EngineRawMessage, context: AccountContext) -> Record? {
        let account = context.account.peerId.toInt64()
        self.lock.lock()
        let shown = self.shownRecords[self.messageName(account, message.id.peerId.toInt64(), message.id.id)]
        self.lock.unlock()
        if let shown {
            return shown
        }
        guard let file = self.encryptedFile(message) else {
            return nil
        }
        if case let .ready(record)? = self.state(self.name(account, file.fileId)) {
            return record
        }
        return nil
    }

    /// The decrypted media as Telegram's own kinds, so every bubble, player and viewer shows it as usual. `record`
    /// holds the details as shown, validated for the signer's trust now.
    private static func media(_ record: Record, id: Int64) -> EngineRawMedia {
        let details = record.details
        let resource = LocalFileMediaResource(fileId: id, size: record.size)
        let size = PixelDimensions(width: Int32(clamping: details.width ?? 0), height: Int32(clamping: details.height ?? 0))
        let duration = min(max(details.duration ?? 0.0, 0.0), LumigramMediaDetails.maxDuration)
        if details.kind == .photo {
            return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: size, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        var attributes: [TelegramMediaFileAttribute] = []
        switch details.kind {
        case .video:
            attributes = [.Video(duration: duration, size: size, flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: record.name)]
        case .round:
            attributes = [.Video(duration: duration, size: size, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        case .gif:
            attributes = [.Animated, .Video(duration: duration, size: size, flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: record.name)]
        case .voice:
            attributes = [.Audio(isVoice: true, duration: Int(duration), title: nil, performer: nil, waveform: details.waveform.flatMap { Data(base64Encoded: $0) })]
        case .audio:
            attributes = [.Audio(isVoice: false, duration: Int(duration), title: details.title, performer: details.performer, waveform: nil), .FileName(fileName: record.name)]
        case .sticker:
            // Sticker views fit the sticker's own size, which mustn't be zero; Telegram's default is 512.
            let stickerSize = size.width > 0 && size.height > 0 ? size : PixelDimensions(width: 512, height: 512)
            attributes = [.Sticker(displayText: details.emoji ?? "", packReference: nil, maskData: nil), .ImageSize(size: stickerSize), .FileName(fileName: record.name)]
            if details.mimeType == "video/webm" {
                attributes.append(.Video(duration: duration, size: stickerSize, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
            }
        case .file, .photo, .text:
            attributes = [.FileName(fileName: record.name)]
        }
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: details.mimeType, size: record.size, attributes: attributes, alternativeRepresentations: [])
    }

    /// Fetches and decrypts the file in `message`, then shows the message again.
    private static func start(_ message: EngineRawMessage, file: TelegramMediaFile, context: AccountContext) {
        let account = context.account.peerId.toInt64()
        let key = self.name(account, file.fileId)
        self.lock.lock()
        // Without a tap, a file may grow only so much when decompressed; a bigger one waits for Decrypt.
        let maxOutput: UInt64? = self.requested.contains(key) ? nil : self.automaticMaxOutput(size: UInt64(max(file.size ?? 0, 0)))
        if self.states[key] != nil {
            self.lock.unlock()
            return
        }
        self.states[key] = .working
        self.lock.unlock()

        let mediaBox = context.account.postbox.mediaBox
        let reference = AnyMediaReference.message(message: MessageReference(message), media: file).resourceReference(file.resource)
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: .file, reference: reference).start(error: { _ in
            self.setState(key, .failed("fetch"))
        })
        let shown = LumigramEncryption.Message(text: "", account: account, chat: message.id.peerId.toInt64(), author: message.author?.id.toInt64(), incoming: message.flags.contains(.Incoming), trustedSender: message.forwardInfo == nil, stableId: message.stableId, id: message.id.id, origin: LumigramEncryptionEngine.origin(message))
        let _ = (mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: false))
        |> filter { $0.complete }
        |> take(1)
        |> deliverOn(self.queue)).start(next: { data in
            fetch.dispose()
            switch self.decrypt(path: data.path, message: shown, ids: self.ids(file.fileId), telegramAccount: context.account, maxOutput: maxOutput) {
            case let .success(record):
                self.remember(account: account, chat: shown.chat, id: self.ids(file.fileId).data, message: message.id.id)
                // The media box moves the file in on its own queue; show it once it is there.
                let _ = (mediaBox.resourceData(LocalFileMediaResource(fileId: self.ids(file.fileId).data), option: .complete(waitUntilFetchStatus: false))
                |> filter { $0.complete }
                |> take(1)
                |> deliverOn(self.queue)).start(next: { _ in
                    self.setState(key, .ready(record))
                    self.redisplay(context: context, ids: [self.currentId(message, key: key, account: account)])
                })
            case let .failure(code):
                self.setState(key, .failed(code))
                // A message sent meanwhile decrypts its sent file instead (`sent`).
                let current = self.currentId(message, key: key, account: account)
                if current != message.id {
                    self.redisplay(context: context, ids: [current])
                }
            }
        })
    }

    private enum Outcome {
        case success(Record)
        case failure(String)
    }

    /// The most a file decrypted without a tap may become: four times its size (at least 1 MB), at most 200 MB.
    static func automaticMaxOutput(size: UInt64) -> UInt64 {
        return min(max(size.multipliedReportingOverflow(by: 4).overflow ? UInt64.max : size * 4, 1 << 20), 200 << 20)
    }

    private static func decrypt(path: String, message: LumigramEncryption.Message, ids: (data: Int64, record: Int64), telegramAccount: Account, maxOutput: UInt64?) -> Outcome {
        guard let own = LumigramEncryptionEngine.ownKey(account: message.account) else {
            return .failure("noKey")
        }
        let senders = LumigramEncryptionEngine.senders(for: message)
        let output = NSTemporaryDirectory() + "lumigram-\(UUID().uuidString)"
        let result: LumigramPGP.DecryptedFile
        do {
            result = try LumigramPGP.decryptFile(input: path, output: output, secretKeys: [own.secretKey] + own.older.map(\.secretKey), senders: senders.publicKeys, chat: LumigramEncryptionEngine.chatName(account: message.account, chat: message.chat), maxOutput: maxOutput)
        } catch let error as LumigramPGP.Failure {
            return .failure(error.code.rawValue)
        } catch {
            return .failure("internal")
        }
        let notations = Dictionary(result.notations.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        let name = notations[self.fileNameNotation].map(self.cleanName) ?? (result.fileName.isEmpty ? "file" : result.fileName)
        let named: LumigramMediaDetails?
        let reading: String
        if let value = notations[self.mediaNotation] {
            do {
                let details = try JSONDecoder().decode(LumigramMediaDetails.self, from: Data(value.utf8))
                named = details
                reading = "\(details.kind.rawValue) \(details.mimeType)"
            } catch {
                named = nil
                reading = "\(value.utf8.count) bytes unreadable (\(self.decodingFailure(error)))"
            }
        } else {
            named = nil
            reading = "nothing among \(result.notations.map { String($0.name.prefix(while: { $0 != "@" })) })"
        }
        let described = named ?? LumigramMediaDetails(kind: .file, mimeType: UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream")
        let trusted: Bool
        if case let .verified(fingerprint, _) = result.signature, senders.match(fingerprint) == .theirs {
            trusted = true
        } else {
            trusted = false
        }
        // What the sender says the file is decides only how it is shown, checked first: anything out of range or
        // that Lumigram can't show stays a file. Only the author's signature can make it more than a file, which is
        // decided each time it is shown (`substituted`), so a key trusted later shows the sticker it signed.
        var details = described.validated(signedByAuthor: true)
        Logger.shared.log("Lumigram", "decrypted file: \(result.notations.count) notations, named \(reading), kept as \(details.kind.rawValue) \(details.mimeType), signer trusted \(trusted)")
        var shownText: String?
        if details.kind == .text {
            // A long text: shown as text when it is small enough and really text, else as the file it is.
            if result.size <= self.maxText, let data = try? Data(contentsOf: URL(fileURLWithPath: output)), let text = String(data: data, encoding: .utf8) {
                shownText = text
            } else {
                details.kind = .file
            }
        }
        var resent: Bool?
        if case .readdressed = result.signature {
            resent = true
        }
        let record = Record(details: details, name: name, caption: notations[self.captionNotation] ?? "", size: result.size, trusted: trusted, quantumSafe: result.quantumSafe, recipients: result.recipients, text: shownText, signer: result.signature.fingerprint, resent: resent, entities: notations[LumigramTextEntity.notation])
        guard let recordData = try? JSONEncoder().encode(record) else {
            try? FileManager.default.removeItem(atPath: output)
            return .failure("internal")
        }
        let mediaBox = telegramAccount.postbox.mediaBox
        mediaBox.moveResourceData(LocalFileMediaResource(fileId: ids.data).id, fromTempPath: output)
        mediaBox.storeResourceData(LocalFileMediaResource(fileId: ids.record).id, data: recordData, synchronous: true)
        return .success(record)
    }

    private static func decodingFailure(_ error: Error) -> String {
        guard let error = error as? DecodingError else {
            return "\(type(of: error))"
        }
        switch error {
        case let .typeMismatch(expected, context):
            return "not \(expected) at \(context.codingPath.map(\.stringValue))"
        case let .valueNotFound(expected, context):
            return "no \(expected) at \(context.codingPath.map(\.stringValue))"
        case let .keyNotFound(key, _):
            return "no \(key.stringValue)"
        case let .dataCorrupted(context):
            return "corrupted at \(context.codingPath.map(\.stringValue))"
        @unknown default:
            return "unknown"
        }
    }

    /// A file name from a notation: a plain name, no folders.
    private static func cleanName(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent.filter { !$0.isNewline }
        return base.isEmpty || base == "." || base == ".." ? "file" : String(base.prefix(200))
    }

    /// Shows the messages again: an unchanged rewrite makes every chat showing one lay it out anew. Messages no
    /// longer stored are skipped.
    static func redisplay(context: AccountContext, ids: [EngineMessage.Id]) {
        guard !ids.isEmpty else {
            return
        }
        let _ = context.account.postbox.transaction { transaction -> Void in
            for id in ids where transaction.messageExists(id: id) {
                transaction.updateMessage(id, update: { current in
                    // The same message stored again (written with inferred types: LumigramUI doesn't import Postbox).
                    return .update(.init(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: .init(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: current.forwardInfo.map { .init($0) }, authorId: current.author?.id, text: current.text, attributes: current.attributes, media: current.media))
                })
            }
        }.start()
    }

    // MARK: Asking, marks, removal

    /// For the message menu: what can be done with an encrypted file not shown decrypted yet.
    enum FileStatus {
        case notEncryptedFile
        case decrypting
        case failed(String)
        case canDecrypt
        case decrypted(trusted: Bool)
    }

    static func status(_ message: EngineRawMessage, context: AccountContext) -> FileStatus {
        let account = context.account.peerId.toInt64()
        self.lock.lock()
        let mark = self.marks[self.messageName(account, message.id.peerId.toInt64(), message.id.id)]
        let shownText = self.shownRecords[self.messageName(account, message.id.peerId.toInt64(), message.id.id)]?.details.kind == .text
        self.lock.unlock()
        if let mark, self.isDecryptedMedia(message) || shownText {
            return .decrypted(trusted: mark)
        }
        guard let file = self.encryptedFile(message) else {
            return .notEncryptedFile
        }
        switch self.state(self.name(account, file.fileId)) {
        case .working?:
            return .decrypting
        case let .failed(code)?:
            return .failed(code)
        case let .ready(record)?:
            return .decrypted(trusted: record.trusted)
        case nil:
            return .canDecrypt
        }
    }

    /// The user asked to decrypt this file (an OpenPGP file someone sent outside an encrypted chat, or a large one).
    static func decryptNow(_ message: EngineRawMessage, context: AccountContext) {
        guard let file = self.encryptedFile(message) else {
            return
        }
        let key = self.name(context.account.peerId.toInt64(), file.fileId)
        self.lock.lock()
        self.requested.insert(key)
        if case .failed? = self.states[key] {
            self.states[key] = nil
        }
        self.lock.unlock()
        self.start(message, file: file, context: context)
    }

    /// Whether the message shows decrypted media (the gallery and the player then use this message, not Postbox's).
    static func isDecryptedMedia(_ message: EngineRawMessage) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return message.media.contains { media in media.id.map { self.shownIds.contains($0) } ?? false }
    }

    static func mark(_ message: LumigramEncryption.Message) -> String? {
        self.lock.lock()
        let trusted = self.marks[self.messageName(message.account, message.chat, message.id)]
        self.lock.unlock()
        return trusted.map { $0 ? LumigramEncryption.lockMark : LumigramEncryption.warningMark }
    }

    private static func storedIdsKey(_ account: Int64) -> String {
        return LumigramDefaults.key("decryptedMedia.\(account)")
    }

    /// Notes which decrypted copies belong to which message (ids only, `"<copy>:<message>"` per chat), so they can be
    /// removed with the chat, the key, or the message.
    private static func remember(account: Int64, chat: Int64, id: Int64, message: Int32, replacing: Int64? = nil) {
        self.lock.lock()
        defer { self.lock.unlock() }
        var all = LumigramDefaults.store.dictionary(forKey: self.storedIdsKey(account)) as? [String: [String]] ?? [:]
        var entries = (all["\(chat)"] ?? []).filter { entry in replacing.map { self.copyId(entry) != $0 } ?? true }
        let entry = "\(id):\(message)"
        if !entries.contains(entry) {
            entries.append(entry)
        }
        all["\(chat)"] = entries
        LumigramDefaults.store.set(all, forKey: self.storedIdsKey(account))
    }

    private static func copyId(_ entry: String) -> Int64? {
        return entry.split(separator: ":").first.flatMap { Int64($0) }
    }

    private static func removeCopies(_ ids: [Int64], telegramAccount: Account?) {
        let resources = ids.flatMap { [LocalFileMediaResource(fileId: $0).id, LocalFileMediaResource(fileId: $0 + 1).id] }
        if let telegramAccount, !resources.isEmpty {
            let _ = telegramAccount.postbox.mediaBox.removeCachedResources(resources, force: true).start()
        }
    }

    /// Removes the decrypted copies of one chat, or of the whole account.
    static func remove(account: Int64, chat: Int64? = nil, telegramAccount: Account?) {
        self.lock.lock()
        var all = LumigramDefaults.store.dictionary(forKey: self.storedIdsKey(account)) as? [String: [String]] ?? [:]
        let removed: [String]
        if let chat {
            removed = all.removeValue(forKey: "\(chat)") ?? []
            LumigramDefaults.store.set(all, forKey: self.storedIdsKey(account))
        } else {
            removed = all.values.flatMap { $0 }
            LumigramDefaults.store.removeObject(forKey: self.storedIdsKey(account))
        }
        self.states = self.states.filter { key, _ in !key.hasPrefix("\(account):") }
        self.sending = self.sending.filter { key, _ in !key.hasPrefix("\(account):") }
        self.marks = self.marks.filter { key, _ in !key.hasPrefix("\(account):") || (chat.map { !key.hasPrefix("\(account):\($0):") } ?? false) }
        self.shownRecords = self.shownRecords.filter { key, _ in !key.hasPrefix("\(account):") || (chat.map { !key.hasPrefix("\(account):\($0):") } ?? false) }
        self.shownCopies = self.shownCopies.filter { key, _ in !key.hasPrefix("\(account):") || (chat.map { !key.hasPrefix("\(account):\($0):") } ?? false) }
        self.lock.unlock()
        self.removeCopies(removed.compactMap(self.copyId), telegramAccount: telegramAccount)
    }

    /// Removes the decrypted copies of messages that are gone (deleted, or removed by their timer), like Telegram
    /// removes its own copy of a deleted message's media.
    static func prune(context: AccountContext) {
        let account = context.account.peerId.toInt64()
        self.lock.lock()
        let all = LumigramDefaults.store.dictionary(forKey: self.storedIdsKey(account)) as? [String: [String]] ?? [:]
        self.lock.unlock()
        var owners: [EngineMessage.Id: [String]] = [:]
        for (chat, entries) in all {
            guard let chat = Int64(chat) else {
                continue
            }
            for entry in entries {
                if let message = entry.split(separator: ":").last.flatMap({ Int32($0) }) {
                    owners[EngineMessage.Id(peerId: EnginePeer.Id(chat), namespace: Namespaces.Message.Cloud, id: message), default: []].append(entry)
                }
            }
        }
        if owners.isEmpty {
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(owners.keys)))
        |> deliverOn(self.queue)).start(next: { existing in
            let gone = Set(owners.filter { existing[$0.key] == nil }.values.flatMap { $0 })
            if gone.isEmpty {
                return
            }
            self.lock.lock()
            var current = LumigramDefaults.store.dictionary(forKey: self.storedIdsKey(account)) as? [String: [String]] ?? [:]
            for (chat, entries) in current {
                current[chat] = entries.filter { !gone.contains($0) }
            }
            LumigramDefaults.store.set(current.filter { !$0.value.isEmpty }, forKey: self.storedIdsKey(account))
            self.lock.unlock()
            self.removeCopies(gone.compactMap(self.copyId), telegramAccount: context.account)
        })
    }
}

/// The message as the chat shows it: with decrypted media in place of an encrypted file (see
/// `LumigramEncryptedMedia`) and an encrypted text's own formatting, its photo or video under dust with Invisible Ink
/// on, and its decrypted text noted for search when that is on.
func lumigramShownMessage(_ message: EngineRawMessage, context: AccountContext) -> EngineRawMessage {
    lumigramPruneOnce(context: context)
    LumigramEncryptionSearch.note(message, context: context)
    let decrypted = LumigramEncryptionEngine.shownMessage(LumigramEncryptedMedia.shownMessage(message, context: context), account: context.account.peerId.toInt64())
    return LumigramInvisibleInk.shownMessage(decrypted, context: context)
}

/// Called with the messages on and just around the screen: decrypts their encrypted files when they fit the most
/// generous of Telegram's automatic download limits (photos, videos, files) for this chat type, network and author.
/// What a file holds is hidden until it is decrypted, and Telegram sees its size anyway; others wait for a tap.
func lumigramDecryptNearScreen(_ messages: [EngineRawMessage], associatedData: ChatMessageItemAssociatedData, context: AccountContext) {
    let settings = context.sharedContext.currentAutomaticMediaDownloadSettings
    let network = associatedData.automaticDownloadNetworkType
    LumigramEncryptedMedia.nearScreen(messages, context: context, autoDownloadLimits: { message in
        if (network == .cellular && !settings.cellular.enabled) || (network == .wifi && !settings.wifi.enabled) {
            return []
        }
        var peerType = associatedData.automaticDownloadPeerType
        if case .group = peerType, let author = message.author?.id, associatedData.contactsPeerIds.contains(author) {
            peerType = .contact
        }
        let categories = effectiveAutodownloadCategories(settings: settings, networkType: network)
        return [categories.photo, categories.video, categories.file].filter { isAutodownloadEnabledForPeerType(peerType, category: $0) }.map { Int64($0.sizeLimit) }
    })
}

/// `message` (as stored, or as a screen shows it) opened as the chat shows it.
private func lumigramOpening(_ message: EngineRawMessage, context: AccountContext) -> LumigramEncryptedMedia.Opening {
    return LumigramEncryptedMedia.opening(lumigramShownMessage(message, context: context), context: context)
}

/// Every screen opens a message's media through here (the chat, shared media, search, downloads, storage usage, the
/// player): it opens as the chat shows it, on its own, since the gallery's and the player's neighbours come from
/// storage as encrypted files. A file Lumigram encrypted that isn't decrypted yet is decrypted first under
/// Telegram's loading indicator, then opened; one that can't be says why rather than opening the encrypted file.
func lumigramOpenChatMessage(_ params: OpenChatMessageParams, open: @escaping (OpenChatMessageParams) -> Bool) -> Bool {
    let context = params.context
    let opened = { (message: EngineRawMessage) -> Bool in
        params.message = message
        params.standalone = true
        params.playlistLocation = nil
        params.gallerySource = nil
        return open(params)
    }
    switch lumigramOpening(params.message, context: context) {
    case .asIs:
        return open(params)
    case let .shown(message):
        return opened(message)
    case .needsDecrypting:
        break
    }
    let message = params.message
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = LumigramStrings(presentationData.strings)
    let decrypting = MetaDisposable()
    // Shown only when decrypting takes a moment, as Telegram does while it loads what a tap opens.
    let progress = (Signal<Never, NoError> { _ in
        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
            decrypting.dispose()
        }))
        params.present(controller, nil, .window(.root))
        return ActionDisposable { [weak controller] in
            Queue.mainQueue().async {
                controller?.dismiss()
            }
        }
    }
    |> runOn(Queue.mainQueue())
    |> delay(0.15, queue: Queue.mainQueue())).start()
    decrypting.set((LumigramEncryptedMedia.decryptForOpening(message, context: context)
    |> afterDisposed {
        Queue.mainQueue().async {
            progress.dispose()
        }
    }
    |> deliverOnMainQueue).start(next: { failure in
        if failure == nil, case let .shown(shown) = lumigramOpening(message, context: context) {
            let _ = opened(shown)
        } else {
            lumigramAlert(context, strings.notDecrypted(failure ?? "internal"))
        }
    }))
    return true
}

/// The media of a message read again from storage, as the chat shows it (Save to Files in the message menu).
func lumigramShownMedia(_ message: EngineRawMessage, context: AccountContext) -> [EngineRawMedia] {
    if case let .shown(shown) = lumigramOpening(message, context: context) {
        return shown.media
    }
    return message.media
}

/// Every share sheet and every hand-off to other apps starts here: the messages shared go to Photos, Files and other
/// apps as the chat shows them, with the decrypted media under its own name and kind. Forwarding still sends the
/// messages themselves, by id.
func lumigramShared(_ subject: ShareControllerSubject, context: AccountContext) -> ShareControllerSubject {
    guard case let .messages(messages) = subject else {
        return subject
    }
    return .messages(messages.map { message -> EngineRawMessage in
        if case let .shown(shown) = lumigramOpening(message, context: context) {
            return shown
        }
        return message
    })
}

private let lumigramPruneLock = NSLock()
private var lumigramPruned = Set<Int64>()

/// Prunes again the next time a chat is shown: on return to the app, so a deleted (or self-destructed) message's
/// decrypted copy and index entry don't wait for the next launch.
func lumigramPruneAgain() {
    lumigramPruneLock.lock()
    lumigramPruned.removeAll()
    lumigramPruneLock.unlock()
}

/// Once per account and launch (and return to the app): what was kept for messages deleted since goes, from the
/// media copies and the index.
private func lumigramPruneOnce(context: AccountContext) {
    let account = context.account.peerId.toInt64()
    lumigramPruneLock.lock()
    let first = lumigramPruned.insert(account).inserted
    lumigramPruneLock.unlock()
    if first {
        LumigramEncryptedMedia.prune(context: context)
        LumigramEncryptionSearch.prune(context: context)
    }
}
