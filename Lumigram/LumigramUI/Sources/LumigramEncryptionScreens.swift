import Foundation
import UIKit
import LocalAuthentication
import UniformTypeIdentifiers
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import LumigramCore
import LumigramPGP

// MARK: UIKit helpers

private func confirm(_ context: AccountContext, text: String, destructive: String, other: (String, () -> Void)? = nil, action: @escaping () -> Void) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    var actions = [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})]
    if let (title, otherAction) = other {
        actions.append(TextAlertAction(type: .genericAction, title: title, action: otherAction))
    }
    actions.append(TextAlertAction(type: .destructiveAction, title: destructive, action: action))
    context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: text, actions: actions), on: .root, blockInteraction: false, completion: {})
}

/// Asks for a passphrase with secure entry, twice when `confirm` (choosing a new one).
private func askPassphrase(_ context: AccountContext, strings: LumigramStrings, message: String, confirm: Bool, completion: @escaping (String) -> Void) {
    let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    alert.addTextField { field in
        field.isSecureTextEntry = true
        field.placeholder = strings.passphrase
        field.textContentType = confirm ? .newPassword : .password
    }
    if confirm {
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = strings.passphraseAgain
            field.textContentType = .newPassword
        }
    }
    alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel))
    alert.addAction(UIAlertAction(title: strings.ok, style: .default) { [weak alert] _ in
        let fields = alert?.textFields ?? []
        let value = fields.first?.text ?? ""
        if confirm && fields.last?.text != value {
            lumigramAlert(context, strings.passphrasesDiffer)
            return
        }
        if confirm && value.count < 12 {
            lumigramAlert(context, strings.passphraseTooShort)
            return
        }
        if !value.isEmpty {
            completion(value)
        }
    })
    context.sharedContext.mainWindow?.presentNative(alert)
}

private func share(_ context: AccountContext, items: [Any], completion: @escaping () -> Void = {}) {
    let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
    controller.completionWithItemsHandler = { _, _, _, _ in
        completion()
    }
    if let view = context.sharedContext.mainWindow?.viewController?.view {
        controller.popoverPresentationController?.sourceView = view
        controller.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1.0, height: 1.0)
    }
    context.sharedContext.mainWindow?.presentNative(controller)
}

private final class DocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
    static var current: DocumentPickerDelegate?
    let completion: (URL) -> Void

    init(completion: @escaping (URL) -> Void) {
        self.completion = completion
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first {
            self.completion(url)
        }
        DocumentPickerDelegate.current = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        DocumentPickerDelegate.current = nil
    }
}

private func pickTextFile(_ context: AccountContext, completion: @escaping (String) -> Void) {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    let delegate = DocumentPickerDelegate { url in
        if let data = try? Data(contentsOf: url, options: [.alwaysMapped]), data.count < 256 * 1024, let text = String(data: data, encoding: .utf8) {
            completion(text)
        }
        try? FileManager.default.removeItem(at: url)
    }
    DocumentPickerDelegate.current = delegate
    picker.delegate = delegate
    context.sharedContext.mainWindow?.presentNative(picker)
}

// MARK: Your key

private func importOwnKey(_ context: AccountContext, strings: LumigramStrings, armored: String, reload: @escaping () -> Void) {
    let account = context.account.peerId.toInt64()
    let run = {
        askPassphrase(context, strings: strings, message: strings.passphraseForImport, confirm: false) { passphrase in
            Queue.concurrentDefaultQueue().async {
                let result = Result { try LumigramPGP.importSecret(armored: armored, passphrase: passphrase) }
                Queue.mainQueue().async {
                    switch result {
                    case let .success(key):
                        if LumigramEncryptionEngine.setOwnKey(key, account: account) {
                            lumigramAlert(context, strings.keyImported(key.key.sharedUserId ?? ""))
                        } else {
                            lumigramAlert(context, strings.importFailed("keychain"))
                        }
                    case let .failure(error):
                        lumigramAlert(context, strings.importFailed((error as? LumigramPGP.Failure)?.code.rawValue ?? ""))
                    }
                    reload()
                }
            }
        }
    }
    if LumigramEncryptionEngine.ownKey(account: account) != nil {
        confirm(context, text: strings.replaceKeyConfirm, destructive: strings.replace, action: run)
    } else {
        run()
    }
}

/// The private key leaves the device only after Face ID or the passcode, protected with a new passphrase.
private func exportPrivateKey(_ context: AccountContext, strings: LumigramStrings) {
    guard let own = LumigramEncryptionEngine.ownKey(account: context.account.peerId.toInt64()) else {
        return
    }
    LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: strings.unlockToExport) { success, _ in
        guard success else {
            return
        }
        Queue.mainQueue().async {
            askPassphrase(context, strings: strings, message: strings.passphraseForExport, confirm: true) { passphrase in
                guard let armored = try? LumigramPGP.exportSecret(secretKey: own.secretKey, passphrase: passphrase) else {
                    return
                }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let url = directory.appendingPathComponent("\(own.info.fingerprint.suffix(16))-secret.asc")
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try Data(armored.utf8).write(to: url, options: [.atomic, .completeFileProtection])
                } catch {
                    return
                }
                share(context, items: [url]) {
                    try? FileManager.default.removeItem(at: directory)
                }
            }
        }
    }
}

func lumigramEncryptionKeyScreen(context: AccountContext) -> ViewController {
    let account = context.account.peerId.toInt64()
    let (controller, _) = lumigramListScreen(context: context, title: { $0.yourKey }) { strings, handle in
        var sections: [LumigramListSection] = []
        if let own = LumigramEncryptionEngine.ownKey(account: account) {
            var rows: [LumigramListSection.Row] = [
                .value(strings.fingerprint, lumigramGroupedFingerprint(own.info.fingerprint)),
                .value(strings.keyName, own.info.sharedUserId ?? own.info.userIds.first ?? ""),
            ]
            switch own.condition {
            case .usable, .missing:
                break
            case .expired:
                rows.append(.value(strings.keyStatus, strings.keyExpired))
            case .unusable:
                rows.append(.value(strings.keyStatus, strings.keyUnusable))
            }
            rows += [
                .button(strings.sharePublicKey, destructive: false, {
                    share(context, items: [own.info.publicKey])
                }),
                .button(strings.rotateKey, destructive: false, {
                    confirm(context, text: strings.rotateKeyConfirm, destructive: strings.rotateKey) {
                        // The new key's message is signed by this one, so contacts take it without a warning;
                        // this one stays to read older messages.
                        LumigramEncryptionEngine.createOwnKey(name: own.info.sharedUserId ?? "Lumigram", account: account) { saved in
                            if !saved {
                                lumigramAlert(context, strings.createKeyFailed)
                            }
                            handle.reload()
                        }
                    }
                }),
                .button(strings.exportPrivateKey, destructive: false, {
                    exportPrivateKey(context, strings: strings)
                }),
            ]
            var footer: String?
            if own.condition != .usable {
                footer = strings.keyExpiredFooter
            } else if !own.older.isEmpty {
                footer = strings.olderKeys(own.older.count)
            }
            sections.append(LumigramListSection(header: strings.yourKey, rows: rows, footer: footer))
            if own.condition != .usable {
                sections.append(LumigramListSection(header: nil, rows: [
                    .button(strings.createKey, destructive: false, {
                        LumigramEncryptionEngine.createOwnKey(context: context) { saved in
                            if !saved {
                                lumigramAlert(context, strings.createKeyFailed)
                            }
                            handle.reload()
                        }
                    }),
                ], footer: nil))
            }
        } else {
            sections.append(LumigramListSection(header: strings.yourKey, rows: [
                .button(strings.createKey, destructive: false, {
                    LumigramEncryptionEngine.createOwnKey(context: context) { saved in
                        if !saved {
                            lumigramAlert(context, strings.createKeyFailed)
                        }
                        handle.reload()
                    }
                }),
            ], footer: nil))
        }
        let applySync = { (value: Bool) in
            LumigramSettings.shared[.encryptionKeySync] = value
            if !LumigramEncryptionEngine.applySyncSetting(account: account) {
                LumigramSettings.shared[.encryptionKeySync] = !value
                let _ = LumigramEncryptionEngine.applySyncSetting(account: account)
                lumigramAlert(context, strings.syncFailed)
            }
            handle.reload()
        }
        sections.append(LumigramListSection(header: nil, rows: [
            .toggle(strings.syncWithICloud, LumigramSettings.shared[.encryptionKeySync], { value in
                if value || LumigramEncryptionEngine.ownKey(account: account) == nil {
                    applySync(value)
                } else {
                    confirm(context, text: strings.syncOffConfirm, destructive: strings.turnOff, other: (strings.exportFirst, {
                        exportPrivateKey(context, strings: strings)
                        handle.reload()
                    }), action: {
                        applySync(false)
                    })
                    handle.reload()
                }
            }),
        ], footer: strings.syncFooter))
        sections.append(LumigramListSection(header: strings.useOwnKeyHeader, rows: [
            .button(strings.importFromFile, destructive: false, {
                pickTextFile(context) { text in
                    importOwnKey(context, strings: strings, armored: text, reload: handle.reload)
                }
            }),
            .button(strings.importFromClipboard, destructive: false, {
                if let text = UIPasteboard.general.string {
                    importOwnKey(context, strings: strings, armored: text, reload: handle.reload)
                }
            }),
        ], footer: strings.importFooter))
        if LumigramEncryptionEngine.ownKey(account: account) != nil {
            sections.append(LumigramListSection(header: nil, rows: [
                .button(strings.removeKey, destructive: true, {
                    confirm(context, text: strings.removeKeyConfirm, destructive: strings.remove, other: (strings.exportFirst, {
                        exportPrivateKey(context, strings: strings)
                    }), action: {
                        LumigramEncryptionEngine.removeOwnKeys(account: account)
                        // What those keys opened goes with them: decrypted media and the search index.
                        LumigramEncryptedMedia.remove(account: account, telegramAccount: context.account)
                        LumigramEncryptionSearch.removeAccount(account)
                        handle.reload()
                    })
                }),
            ], footer: nil))
        }
        return sections
    }
    return controller
}

// MARK: A chat's encryption

private func peerStatus(_ entry: LumigramPeerKey, own: LumigramOwnKeyCondition, strings: LumigramStrings) -> String {
    switch LumigramEncryptionRules.chatState(entry, own: own) {
    case .on:
        return entry.verified ? strings.encryptionOnVerified : strings.encryptionOn
    case .paused:
        return strings.encryptionPausedShort
    case .missingKeys:
        return strings.encryptionWaiting
    case .unavailable:
        return entry.lost ? strings.encryptionLost : strings.encryptionNoOwnKey
    case .off:
        if entry.sendUnencrypted {
            return strings.encryptionOff
        } else if entry.enabled {
            return strings.encryptionWaiting
        } else if entry.key != nil {
            return strings.encryptionOffered
        }
        return strings.encryptionOff
    }
}

/// A group's encryption: on or off, strict mode, and who can't read it.
private func groupEncryptionSections(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings, handle: LumigramListScreenHandle, names: [Int64: String]) -> [LumigramListSection] {
    let account = context.account.peerId.toInt64()
    let group = peerId.toInt64()
    let store = LumigramEncryptionStore.shared(account: account)
    let entry = store.peer(group)
    let own = LumigramEncryptionEngine.ownKeyCondition(account: account)
    let status: String
    switch LumigramEncryptionEngine.state(account: account, chat: group) {
    case .on:
        status = strings.encryptionOn
    case .paused:
        status = strings.encryptionPausedShort
    case .missingKeys:
        status = strings.encryptionWaiting
    case .unavailable:
        status = entry.lost ? strings.encryptionLost : strings.encryptionNoOwnKey
    case .off:
        status = strings.encryptionOff
    }
    var rows: [LumigramListSection.Row] = [.value(strings.encryptionStatus, status)]
    let tooLarge = (LumigramEncryptedGroups.members(account: account, group: group)?.count ?? 0) > LumigramEncryptionRules.maxGroupMembers
    if !entry.enabled || entry.sendUnencrypted || entry.lost, own != .expired, own != .unusable, own != nil, !tooLarge {
        rows.append(.button(strings.turnOn, destructive: false, {
            lumigramConfirmTurnOn(context: context, peerId: peerId) {
                handle.reload()
            }
        }))
    }
    var sections = [LumigramListSection(header: nil, rows: rows, footer: tooLarge ? strings.groupTooLarge : nil)]
    guard entry.enabled else {
        return sections
    }
    sections.append(LumigramListSection(header: nil, rows: [
        .toggle(strings.strictMode, entry.strict, { value in
            store.update(group) { $0.strict = value }
            handle.reload()
        }),
    ], footer: strings.strictFooter))
    let leftOut = LumigramEncryptedGroups.membersLeftOut(account: account, group: group)
    if !leftOut.isEmpty {
        sections.append(LumigramListSection(header: strings.cantReadHeader, rows: leftOut.map { member -> LumigramListSection.Row in
            let memberEntry = store.peer(member)
            // A key they shared that strict mode is waiting on: Trust here counts in every chat with them.
            if memberEntry.key != nil, !LumigramEncryptionRules.isTrusted(memberEntry) {
                return .disclosure(names[member] ?? "", label: strings.trust, {
                    store.update(member) { LumigramEncryptionRules.trust(&$0) }
                    LumigramEncryptionEngine.forgetDecrypted()
                    handle.reload()
                })
            }
            return .disclosure(names[member] ?? "", label: "", {
                handle.push(lumigramChatEncryptionScreen(context: context, peerId: EnginePeer.Id(member)))
            })
        }, footer: nil))
    }
    var other: [LumigramListSection.Row] = []
    if LumigramEncryptionSearch.isOn {
        other.append(.disclosure(strings.searchEncrypted, label: "", {
            handle.push(lumigramEncryptionSearchScreen(context: context, chat: peerId))
        }))
    }
    other.append(.button(strings.sendKeyAgain, destructive: false, {
        LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
        handle.reload()
    }))
    other.append(.button(strings.turnOff, destructive: true, {
        store.update(group) { LumigramEncryptionRules.forget(&$0) }
        LumigramEncryptedGroups.stopWatching(account: account, group: group)
        LumigramEncryptedMedia.remove(account: account, chat: group, telegramAccount: context.account)
        LumigramEncryptionSearch.removeChat(account: account, chat: group)
        LumigramEncryptionEngine.forgetDecrypted()
        handle.reload()
    }))
    sections.append(LumigramListSection(header: nil, rows: other, footer: nil))
    return sections
}

func lumigramChatEncryptionScreen(context: AccountContext, peerId: EnginePeer.Id) -> ViewController {
    let account = context.account.peerId.toInt64()
    let peer = peerId.toInt64()
    let ownChat = peer == account
    let store = LumigramEncryptionStore.shared(account: account)
    var names: [Int64: String] = [:]
    let (controller, handle) = lumigramListScreen(context: context, title: { $0.encryption }) { strings, handle in
        if LumigramEncryptedGroups.isGroup(peer) {
            return groupEncryptionSections(context: context, peerId: peerId, strings: strings, handle: handle, names: names)
        }
        let entry = store.peer(peer)
        let own = LumigramEncryptionEngine.ownKey(account: account)
        var sections: [LumigramListSection] = []
        var statusRows: [LumigramListSection.Row] = [.value(strings.encryptionStatus, peerStatus(entry, own: own?.condition ?? .missing, strings: strings))]
        if LumigramEncryptionEngine.turnOnAction(account: account, chat: peer) != nil {
            statusRows.append(.button(strings.turnOn, destructive: false, {
                lumigramConfirmTurnOn(context: context, peerId: peerId) {
                    handle.reload()
                }
            }))
        }
        if !entry.enabled, lumigramOffersSendKey(account: account, chat: peer) {
            statusRows.append(.button(strings.sendMyKey, destructive: false, {
                lumigramConfirmSendKey(context: context, peerId: peerId) {
                    handle.reload()
                }
            }))
        }
        if entry.strict, entry.key != nil, !LumigramEncryptionRules.isTrusted(entry) {
            statusRows.append(.button(strings.trust, destructive: false, {
                store.update(peer) { LumigramEncryptionRules.trust(&$0) }
                LumigramEncryptionEngine.forgetDecrypted()
                handle.reload()
            }))
        }
        sections.append(LumigramListSection(header: nil, rows: statusRows, footer: nil))
        if entry.replaced != nil, let key = entry.key {
            // Their key changed and took over; going back is possible until it is trusted or verified.
            sections.append(LumigramListSection(header: strings.keyChangedHeader, rows: [
                .value(strings.newFingerprint, lumigramGroupedFingerprint(key.fingerprint)),
                .button(strings.keepPreviousKey, destructive: false, {
                    store.update(peer) { LumigramEncryptionRules.keepPreviousKey(&$0) }
                    LumigramEncryptionEngine.forgetDecrypted()
                    handle.reload()
                }),
            ], footer: nil))
        }
        if let pending = entry.pending {
            let use = { (title: String) -> LumigramListSection.Row in
                return .button(title, destructive: false, {
                    store.update(peer) { LumigramEncryptionRules.useNewKey(&$0) }
                    LumigramEncryptionEngine.forgetDecrypted()
                    handle.reload()
                })
            }
            if entry.key != nil {
                sections.append(LumigramListSection(header: strings.keyChangedHeader, rows: [
                    .value(strings.newFingerprint, lumigramGroupedFingerprint(pending.fingerprint)),
                    use(strings.useNewKey),
                    .button(strings.keepCurrentKey, destructive: false, {
                        store.update(peer) { LumigramEncryptionRules.keepCurrentKey(&$0) }
                        LumigramEncryptionEngine.forgetDecrypted()
                        handle.reload()
                    }),
                ], footer: entry.verified ? strings.keyChangedVerifiedFooter : strings.keyChangedFooter))
            } else {
                sections.append(LumigramListSection(header: strings.keyRejectedHeader, rows: [
                    .value(strings.newFingerprint, lumigramGroupedFingerprint(pending.fingerprint)),
                    use(strings.useThisKey),
                ], footer: strings.keyRejectedFooter))
            }
        }
        if let key = entry.key, let own, !ownChat {
            let code = (try? LumigramPGP.safetyCode(key.fingerprint, own.info.fingerprint)) ?? ""
            sections.append(LumigramListSection(header: strings.verifyHeader, rows: [
                .monospace(code),
                .value(strings.theirFingerprint, lumigramGroupedFingerprint(key.fingerprint)),
                .value(strings.yourFingerprint, lumigramGroupedFingerprint(own.info.fingerprint)),
                .button(strings.verifyInPerson, destructive: false, {
                    handle.push(LumigramVerifyScreen(context: context, code: code, verified: {
                        // One scan is enough: we mark them verified, and tell them, so they can verify us with a tap.
                        store.update(peer) {
                            $0.verified = true
                            $0.replaced = nil
                        }
                        LumigramEncryptionEngine.sendVerifiedNotice(context: context, peerId: peerId)
                        handle.reload()
                    }))
                }),
                .button(entry.verified ? strings.unmarkVerified : strings.markVerified, destructive: false, {
                    store.update(peer) {
                        $0.verified.toggle()
                        if $0.verified {
                            $0.replaced = nil
                        }
                    }
                    handle.reload()
                }),
            ], footer: strings.verifyFooter))
        }
        if entry.enabled && !entry.sendUnencrypted && !ownChat {
            sections.append(LumigramListSection(header: nil, rows: [
                .toggle(strings.strictMode, entry.strict, { value in
                    store.update(peer) { $0.strict = value }
                    handle.reload()
                }),
            ], footer: strings.strictFooter))
            // Off only stops encrypting what the user sends: their key, its trust and the keys exchanged stay.
            sections.append(LumigramListSection(header: nil, rows: [
                .button(strings.turnOffEncryption, destructive: false, {
                    store.update(peer) { LumigramEncryptionRules.turnOff(&$0) }
                    handle.reload()
                }),
            ], footer: strings.turnOffFooter))
        }
        var otherRows: [LumigramListSection.Row] = []
        if own?.condition == .usable, entry.enabled, entry.sentOwnKey != nil, !ownChat {
            otherRows.append(.button(strings.sendKeyAgain, destructive: false, {
                LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
                handle.reload()
            }))
        }
        if entry.key != nil || entry.pending != nil || entry.enabled || entry.lost {
            otherRows.append(.button(ownChat ? strings.turnOff : strings.forgetTheirKey, destructive: true, {
                store.update(peer) { LumigramEncryptionRules.forget(&$0) }
                LumigramEncryptedMedia.remove(account: account, chat: peer, telegramAccount: context.account)
                LumigramEncryptionSearch.removeChat(account: account, chat: peer)
                LumigramEncryptionEngine.forgetDecrypted()
                handle.reload()
            }))
        }
        if entry.enabled, LumigramEncryptionSearch.isOn {
            sections.append(LumigramListSection(header: nil, rows: [
                .disclosure(strings.searchEncrypted, label: "", {
                    handle.push(lumigramEncryptionSearchScreen(context: context, chat: peerId))
                }),
            ], footer: nil))
        }
        if !otherRows.isEmpty {
            sections.append(LumigramListSection(header: nil, rows: otherRows, footer: ownChat ? nil : strings.forgetFooter))
        }
        return sections
    }
    if LumigramEncryptedGroups.isGroup(peer) {
        LumigramEncryptedGroups.watch(context: context, group: peerId)
        // Members' names for the list of those without a key; the list itself may arrive a moment later.
        let _ = (Signal<Void, NoError>.single(Void()) |> then(Signal<Void, NoError>.single(Void()) |> delay(1.0, queue: .mainQueue())) |> then(Signal<Void, NoError>.single(Void()) |> delay(3.0, queue: .mainQueue()))
        |> mapToSignal { _ -> Signal<[EnginePeer.Id: EnginePeer?], NoError> in
            let ids = (LumigramEncryptedGroups.members(account: account, group: peer) ?? []).map { EnginePeer.Id($0) }
            return context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        }
        |> deliverOnMainQueue).start(next: { peers in
            for (id, peer) in peers {
                if let peer {
                    names[id.toInt64()] = peer.compactDisplayTitle
                }
            }
            handle.reload()
        })
    }
    return controller
}

func lumigramEncryptionContactsScreen(context: AccountContext) -> ViewController {
    let account = context.account.peerId.toInt64()
    let store = LumigramEncryptionStore.shared(account: account)
    var names: [Int64: String] = [:]
    let (controller, handle) = lumigramListScreen(context: context, title: { $0.contactsKeys }) { strings, handle in
        let peers = store.all.filter { $0.value.key != nil || $0.value.pending != nil }.sorted { (names[$0.key] ?? "") < (names[$1.key] ?? "") }
        guard !peers.isEmpty else {
            return [LumigramListSection(header: nil, rows: [], footer: strings.noContactsKeys)]
        }
        return [LumigramListSection(header: nil, rows: peers.map { peer, entry -> LumigramListSection.Row in
            let label = entry.pending != nil ? strings.keyChanged : (entry.verified ? strings.verified : strings.unverified)
            return .disclosure(names[peer] ?? "\(EnginePeer.Id(peer).id._internalGetInt64Value())", label: label, {
                handle.push(lumigramChatEncryptionScreen(context: context, peerId: EnginePeer.Id(peer)))
            })
        }, footer: nil)]
    }
    let ids = store.all.keys.map { EnginePeer.Id($0) }
    let _ = (context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
    |> deliverOnMainQueue).start(next: { peers in
        for (id, peer) in peers {
            if let peer {
                names[id.toInt64()] = peer.compactDisplayTitle
            }
        }
        handle.reload()
    })
    return controller
}

// MARK: Profile row

/// The Encryption row on a user's profile: its state, and a tap opens the chat's encryption screen.
func lumigramEncryptionInfoRow(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings) -> LumigramInfoRow? {
    if LumigramEncryptedGroups.isGroup(peerId.toInt64()) {
        let enabled = LumigramEncryptionStore.shared(account: context.account.peerId.toInt64()).peer(peerId.toInt64()).enabled
        return LumigramInfoRow(label: strings.encryption, text: enabled ? strings.encryptionOn : strings.encryptionOff + " · " + strings.turnOn, copyable: false, action: {
            lumigramPush(context, lumigramChatEncryptionScreen(context: context, peerId: peerId))
        })
    }
    guard peerId.namespace == Namespaces.Peer.CloudUser else {
        return nil
    }
    let account = context.account.peerId.toInt64()
    let entry = LumigramEncryptionStore.shared(account: account).peer(peerId.toInt64())
    var text = peerStatus(entry, own: LumigramEncryptionEngine.ownKey(account: account)?.condition ?? .missing, strings: strings)
    if !entry.enabled && !entry.sendUnencrypted {
        text += " · " + strings.turnOn
    }
    return LumigramInfoRow(label: strings.encryption, text: text, copyable: false, action: {
        lumigramPush(context, lumigramChatEncryptionScreen(context: context, peerId: peerId))
    })
}
