import Foundation
import UIKit
import LocalAuthentication
import UniformTypeIdentifiers
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import PresentationDataUtils
import TelegramStringFormatting
import LumigramBase
import LumigramCore
import LumigramPGP
import LumigramText

/// Encrypted backups: the signed-in accounts' sessions and encryption state and Lumigram's settings, as one OpenPGP
/// file encrypted to the accounts' own keys and signed by the current one. Own secret keys never go in; they reach a
/// new device through iCloud Keychain or Your Key's import. A restored session is the same Telegram session as on
/// the device that made the backup (Telegram's own `AccountBackupData`, which `accountWithId` signs in with).
enum LumigramBackup {
    struct AccountData: Codable {
        let peerId: Int64
        let name: String
        let session: AccountBackupData?
        let testing: Bool
        let encryption: [Int64: LumigramPeerKey]
    }

    struct Contents: Codable {
        static let currentVersion = 1
        let version: Int
        let accounts: [AccountData]
        /// `LumigramSettings.backup()` as a binary property list.
        let settings: Data
    }

    private static let lastKey = LumigramDefaults.key("lastBackup")
    private static let folderKey = LumigramDefaults.key("backupFolder")
    private static let queue = Queue(name: "lumigram.backup")
    private static var running = false

    static var last: Date? {
        return (LumigramDefaults.store.object(forKey: self.lastKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// Backs up once a week while Automatic Backup is on, when the app comes to the front.
    static func start(sharedContext: SharedAccountContext) {
        let _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            let _ = (sharedContext.activeAccountContexts
            |> take(1)
            |> deliverOnMainQueue).start(next: { primary, _, _ in
                if let context = primary {
                    self.backUpIfDue(context: context)
                }
            })
        }
    }

    static func backUpIfDue(context: AccountContext) {
        if LumigramSettings.shared[.autoBackup] && LumigramBackups.isDue(last: self.last?.timeIntervalSince1970, now: Date().timeIntervalSince1970) {
            self.backUp(context: context) { _ in }
        }
    }

    // MARK: Backing up

    /// Backs up to the chosen place, making the account's key first if it has none; completes on the main queue.
    static func backUp(context: AccountContext, createsKey: Bool = true, completion: @escaping (Bool) -> Void) {
        guard !self.running else {
            return
        }
        let account = context.account.peerId.toInt64()
        guard let condition = LumigramEncryptionEngine.ownKeyCondition(account: account) else {
            completion(false)
            return
        }
        guard condition == .usable else {
            guard createsKey else {
                completion(false)
                return
            }
            LumigramEncryptionEngine.createOwnKey(context: context) { saved in
                if saved {
                    self.backUp(context: context, createsKey: false, completion: completion)
                } else {
                    completion(false)
                }
            }
            return
        }
        self.running = true
        let finish = { (saved: Bool) in
            Queue.mainQueue().async {
                self.running = false
                if saved {
                    LumigramDefaults.store.set(Date().timeIntervalSince1970, forKey: self.lastKey)
                }
                completion(saved)
            }
        }
        let _ = (self.contents(sharedContext: context.sharedContext)
        |> deliverOn(self.queue)).start(next: { contents in
            let date = Date()
            guard let own = LumigramEncryptionEngine.ownKey(account: account), let file = self.encrypt(contents, own: own, name: LumigramBackups.name(at: date)) else {
                finish(false)
                return
            }
            if LumigramSettings.shared[.backupToFiles] {
                finish(self.saveToFolder(file))
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            } else {
                self.sendToSavedMessages(context: context, file: file)
                finish(true)
            }
        })
    }

    private static func contents(sharedContext: SharedAccountContext) -> Signal<Contents, NoError> {
        return combineLatest(sharedContext.activeAccountContexts |> take(1), sharedContext.accountManager.accountRecords() |> take(1))
        |> mapToSignal { active, records -> Signal<Contents, NoError> in
            let accounts = active.accounts.map { item -> Signal<AccountData, NoError> in
                let (id, context, _) = item
                let session = records.records.first(where: { $0.id == id })?.attributes.lazy.compactMap { attribute -> AccountBackupData? in
                    if case let .backupData(backup) = attribute {
                        return backup.data
                    }
                    return nil
                }.first
                return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> map { peer -> AccountData in
                    let peerId = context.account.peerId.toInt64()
                    let encryption = LumigramEncryptionStore.shared(account: peerId).all.mapValues(LumigramEncryptionSync.shared)
                    return AccountData(peerId: peerId, name: peer?.compactDisplayTitle ?? "", session: session, testing: context.account.testingEnvironment, encryption: encryption)
                }
            }
            return combineLatest(accounts)
            |> map { accounts -> Contents in
                let settings = (try? PropertyListSerialization.data(fromPropertyList: LumigramSettings.shared.backup(), format: .binary, options: 0)) ?? Data()
                return Contents(version: Contents.currentVersion, accounts: accounts, settings: settings)
            }
        }
    }

    /// The encrypted file in a new temporary folder. The plain copy exists only while it is encrypted.
    private static func encrypt(_ contents: Contents, own: LumigramOwnKeyInfo, name: String) -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let plain = directory.appendingPathComponent("backup.json")
        let output = directory.appendingPathComponent(name)
        let keys = contents.accounts.compactMap { LumigramEncryptionEngine.ownKey(account: $0.peerId) }.filter { $0.condition == .usable }
        let recipients = Set(keys.map(\.info.publicKey) + [own.info.publicKey])
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(contents).write(to: plain, options: [.atomic, .completeFileProtection])
            defer {
                try? FileManager.default.removeItem(at: plain)
            }
            try LumigramPGP.encryptFile(input: plain.path, output: output.path, recipients: Array(recipients), secretKey: own.secretKey, notations: [])
            return output
        } catch {
            try? FileManager.default.removeItem(at: directory)
            return nil
        }
    }

    private static func sendToSavedMessages(context: AccountContext, file url: URL) {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let resource = LocalFileMediaResource(fileId: Int64.random(in: 1 ... Int64.max), size: size)
        context.account.postbox.mediaBox.moveResourceData(resource.id, fromTempPath: url.path)
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: 1 ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pgp-encrypted", size: size, attributes: [.FileName(fileName: url.lastPathComponent)], alternativeRepresentations: [])
        let _ = enqueueMessages(account: context.account, peerId: context.account.peerId, messages: [.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
        let _ = self.savedBackups(context: context).start(next: { messages in
            let older = messages.filter { $0.media.contains { ($0 as? TelegramMediaFile)?.fileName != url.lastPathComponent } }
            let _ = context.engine.messages.deleteMessagesInteractively(messageIds: older.dropFirst(LumigramBackups.kept - 1).map(\.id), type: .forEveryone).start()
        })
    }

    private static func saveToFolder(_ file: URL) -> Bool {
        guard let folder = self.folder(), folder.startAccessingSecurityScopedResource() else {
            return false
        }
        defer {
            folder.stopAccessingSecurityScopedResource()
        }
        do {
            try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        } catch {
            return false
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in LumigramBackups.surplus(names) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        return true
    }

    // MARK: Places

    /// Backups in the account's Saved Messages that it sent itself, newest first.
    static func savedBackups(context: AccountContext) -> Signal<[EngineRawMessage], NoError> {
        return context.engine.messages.searchMessages(location: .peer(peerId: context.account.peerId, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "", state: nil, limit: 100)
        |> map { result, _ -> [EngineRawMessage] in
            return result.messages.filter { message in
                return message.forwardInfo == nil && !message.flags.contains(.Incoming) && message.media.contains { ($0 as? TelegramMediaFile)?.fileName.map(LumigramBackups.isBackup) ?? false }
            }.sorted { $0.id.id > $1.id.id }
        }
    }

    static func folder() -> URL? {
        guard let bookmark = LumigramDefaults.store.data(forKey: self.folderKey) else {
            return nil
        }
        var stale = false
        let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        if stale, let url, let renewed = try? url.bookmarkData() {
            LumigramDefaults.store.set(renewed, forKey: self.folderKey)
        }
        return url
    }

    static func setFolder(_ url: URL) -> Bool {
        guard url.startAccessingSecurityScopedResource() else {
            return false
        }
        defer {
            url.stopAccessingSecurityScopedResource()
        }
        guard let bookmark = try? url.bookmarkData() else {
            return false
        }
        LumigramDefaults.store.set(bookmark, forKey: self.folderKey)
        return true
    }

    // MARK: Restoring

    /// Opens a backup with any own key on this device. Only a backup signed by one of the user's own keys counts:
    /// anyone can encrypt a file to a public key, and a planted one would sign in to their account or trust their keys.
    static func open(path: String) -> Contents? {
        let secretKeys = LumigramKeychainBackend(accessGroup: LumigramDefaults.appGroup).allSecretKeys()
        let own = secretKeys.compactMap { try? LumigramPGP.ownKeyStatus(secretKey: $0).key }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let output = directory.appendingPathComponent("backup.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            let result = try LumigramPGP.decryptFile(input: path, output: output.path, secretKeys: secretKeys, senders: own.map(\.publicKey), maxOutput: 16 * 1024 * 1024)
            guard case let .verified(signer, _) = result.signature, own.contains(where: { $0.fingerprint == signer }) else {
                return nil
            }
            let contents = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: output))
            return contents.version == Contents.currentVersion ? contents : nil
        } catch {
            return nil
        }
    }

    /// Restores the chosen accounts (their session unless they are signed in here, and their encryption state, merged
    /// so no chat becomes less safe) and, if asked, the settings.
    static func restore(_ contents: Contents, accounts: Set<Int64>, settings: Bool, sharedContext: SharedAccountContext, completion: @escaping () -> Void) {
        if settings, let values = (try? PropertyListSerialization.propertyList(from: contents.settings, format: nil)) as? [String: Any] {
            LumigramSettings.shared.restore(values)
        }
        let chosen = contents.accounts.filter { accounts.contains($0.peerId) }
        for account in chosen {
            LumigramEncryptionStore.shared(account: account.peerId).merge(account.encryption.mapValues { [$0] }, mergeKeys: { stored, incoming in
                return try? LumigramPGP.mergePublic(stored: stored, incoming: incoming)
            })
        }
        let _ = (sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { active in
            return sharedContext.accountManager.transaction { transaction -> Void in
                self.addSessions(chosen, transaction: transaction, active: active.accounts.map { $0.1.account.peerId.toInt64() })
            }
        }
        |> deliverOnMainQueue).start(completed: completion)
    }

    /// New account records for the sessions of accounts not signed in here; Telegram signs in with them on start.
    private static func addSessions(_ accounts: [AccountData], transaction: AccountManagerModifier<TelegramAccountManagerTypes>, active: [Int64]) {
        let records = transaction.getRecords().filter { record in
            !record.attributes.contains { if case .loggedOut = $0 { return true } else { return false } }
        }
        let signedIn = Set(active).union(records.flatMap { record in
            record.attributes.compactMap { attribute -> Int64? in
                if case let .backupData(backup) = attribute {
                    return backup.data?.peerId
                }
                return nil
            }
        })
        var order = records.flatMap { record in
            record.attributes.compactMap { attribute -> Int32? in
                if case let .sortOrder(sortOrder) = attribute {
                    return sortOrder.order
                }
                return nil
            }
        }.max() ?? 0
        for account in accounts where !signedIn.contains(account.peerId) {
            guard let session = account.session, session.peerId == account.peerId else {
                continue
            }
            order += 1
            var attributes: [TelegramAccountManagerTypes.Attribute] = [.backupData(AccountBackupDataAttribute(data: session)), .sortOrder(AccountSortOrderAttribute(order: order))]
            if account.testing {
                attributes.append(.environment(AccountEnvironmentAttribute(environment: .test)))
            }
            let _ = transaction.createRecord(attributes)
        }
    }
}

// MARK: Screens

func lumigramBackupScreen(context: AccountContext) -> ViewController {
    var saved: [EngineRawMessage] = []
    let (controller, handle) = lumigramListScreen(context: context, title: { $0[.backup] }) { strings, handle in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let date = { (timestamp: Int32) in
            stringForMediumDate(timestamp: timestamp, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
        }
        let place = LumigramSettings.shared[.backupToFiles] ? (LumigramBackup.folder()?.lastPathComponent ?? strings[.backupFiles]) : presentationData.strings.DialogList_SavedMessages
        var rows: [LumigramListSection.Row] = [
            .button(strings[.backUpNow], destructive: false, {
                LumigramBackup.backUp(context: context) { saved in
                    lumigramToast(context, saved ? strings[.backupSaved] : strings[.backupFailed])
                    handle.reload()
                }
            }),
            .toggle(strings[.autoBackup], LumigramSettings.shared[.autoBackup], { value in
                LumigramSettings.shared[.autoBackup] = value
                LumigramBackup.backUpIfDue(context: context)
                handle.reload()
            }),
            .disclosure(strings[.backupSaveTo], label: place, {
                chooseBackupPlace(context: context, strings: strings, reload: handle.reload)
            }),
        ]
        if let last = LumigramBackup.last {
            rows.append(.value(strings[.lastBackup], date(Int32(last.timeIntervalSince1970))))
        }
        let restoreRows = saved.prefix(LumigramBackups.kept).map { message -> LumigramListSection.Row in
            .disclosure(date(message.timestamp), label: "", {
                fetchBackup(context: context, message: message) { path in
                    openBackup(context: context, strings: strings, path: path, push: handle.push)
                }
            })
        } + [
            .disclosure(strings[.restoreFromFile], label: "", {
                pickBackupFile(context: context) { path in
                    openBackup(context: context, strings: strings, path: path, removesFile: true, push: handle.push)
                }
            }),
        ]
        return [
            LumigramListSection(header: nil, rows: rows, footer: strings[.backupFooter]),
            LumigramListSection(header: strings[.restore], rows: restoreRows, footer: nil),
        ]
    }
    let _ = (LumigramBackup.savedBackups(context: context)
    |> deliverOnMainQueue).start(next: { messages in
        saved = messages
        handle.reload()
    })
    return controller
}

private func chooseBackupPlace(context: AccountContext, strings: LumigramStrings, reload: @escaping () -> Void) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: strings[.backupSaveTo], actions: [
        TextAlertAction(type: .genericAction, title: presentationData.strings.DialogList_SavedMessages, action: {
            LumigramSettings.shared[.backupToFiles] = false
            reload()
        }),
        TextAlertAction(type: .genericAction, title: strings[.backupFiles], action: {
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
            let delegate = DocumentPickerDelegate { url in
                if LumigramBackup.setFolder(url) {
                    LumigramSettings.shared[.backupToFiles] = true
                }
                reload()
            }
            DocumentPickerDelegate.current = delegate
            picker.delegate = delegate
            context.sharedContext.mainWindow?.presentNative(picker)
        }),
        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
    ], actionLayout: .vertical), on: .root)
}

private func pickBackupFile(context: AccountContext, completion: @escaping (String) -> Void) {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    let delegate = DocumentPickerDelegate { url in
        completion(url.path)
    }
    DocumentPickerDelegate.current = delegate
    picker.delegate = delegate
    context.sharedContext.mainWindow?.presentNative(picker)
}

/// The backup file of a Saved Messages message, downloaded if needed.
private func fetchBackup(context: AccountContext, message: EngineRawMessage, completion: @escaping (String) -> Void) {
    guard let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first else {
        return
    }
    let mediaBox = context.account.postbox.mediaBox
    let reference = AnyMediaReference.message(message: MessageReference(message), media: file).resourceReference(file.resource)
    let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: .file, reference: reference).start()
    let _ = (mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: false))
    |> filter { $0.complete }
    |> take(1)
    |> deliverOnMainQueue).start(next: { data in
        fetch.dispose()
        completion(data.path)
    })
}

/// After Face ID or the passcode, opens the backup and shows what it holds to restore.
private func openBackup(context: AccountContext, strings: LumigramStrings, path: String, removesFile: Bool = false, push: @escaping (ViewController) -> Void) {
    let open = { (unlocked: Bool) in
        Queue.concurrentDefaultQueue().async {
            let contents = unlocked ? LumigramBackup.open(path: path) : nil
            if removesFile {
                try? FileManager.default.removeItem(atPath: path)
            }
            Queue.mainQueue().async {
                if let contents {
                    push(restoreScreen(context: context, contents: contents))
                } else if unlocked {
                    lumigramAlert(context, strings[.restoreCantOpen])
                }
            }
        }
    }
    let unlock = LAContext()
    if unlock.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
        unlock.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: strings[.unlockToRestore]) { success, _ in
            open(success)
        }
    } else {
        open(true) // no passcode on this device: nothing to ask for
    }
}

private func restoreScreen(context: AccountContext, contents: LumigramBackup.Contents) -> ViewController {
    var accounts = Set(contents.accounts.map(\.peerId))
    var settings = true
    let (controller, _) = lumigramListScreen(context: context, title: { $0[.restore] }) { strings, handle in
        let rows = contents.accounts.map { account -> LumigramListSection.Row in
            .toggle(account.name, accounts.contains(account.peerId), { value in
                if value {
                    accounts.insert(account.peerId)
                } else {
                    accounts.remove(account.peerId)
                }
                handle.reload()
            })
        } + [
            .toggle(strings[.restoreSettings], settings, { value in
                settings = value
                handle.reload()
            }),
        ]
        return [
            LumigramListSection(header: nil, rows: rows, footer: strings[.restoreFooter]),
            LumigramListSection(header: nil, rows: [
                .button(strings[.restore], destructive: false, {
                    LumigramBackup.restore(contents, accounts: accounts, settings: settings, sharedContext: context.sharedContext) {
                        lumigramToast(context, strings[.restored])
                        handle.controller?.dismiss()
                    }
                }),
            ], footer: nil),
        ]
    }
    return controller
}
