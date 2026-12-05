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
import LumigramText
import LumigramUIHooks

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
        field.placeholder = strings[.passphrase]
        field.textContentType = confirm ? .newPassword : .password
    }
    if confirm {
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = strings[.passphraseAgain]
            field.textContentType = .newPassword
        }
    }
    alert.addAction(UIAlertAction(title: strings[.cancel], style: .cancel))
    alert.addAction(UIAlertAction(title: strings[.ok], style: .default) { [weak alert] _ in
        let fields = alert?.textFields ?? []
        let value = fields.first?.text ?? ""
        if confirm && fields.last?.text != value {
            lumigramAlert(context, strings[.passphrasesDiffer])
            return
        }
        if confirm && value.count < 12 {
            lumigramAlert(context, strings[.passphraseTooShort])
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

final class DocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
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
        askPassphrase(context, strings: strings, message: strings[.passphraseForImport], confirm: false) { passphrase in
            Queue.concurrentDefaultQueue().async {
                let result = Result { try LumigramPGP.importSecret(armored: armored, passphrase: passphrase) }
                Queue.mainQueue().async {
                    switch result {
                    case let .success(key):
                        if LumigramEncryptionEngine.setOwnKey(key, account: account) {
                            lumigramAlert(context, strings[.keyImported, ["name": key.key.sharedUserId ?? ""]])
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
        confirm(context, text: strings[.replaceKeyConfirm], destructive: strings[.replace], action: run)
    } else {
        run()
    }
}

/// The private key leaves the device only after Face ID or the passcode, protected with a new passphrase.
private func exportPrivateKey(_ context: AccountContext, strings: LumigramStrings) {
    guard let own = LumigramEncryptionEngine.ownKey(account: context.account.peerId.toInt64()) else {
        return
    }
    LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: strings[.unlockToExport]) { success, _ in
        guard success else {
            return
        }
        Queue.mainQueue().async {
            askPassphrase(context, strings: strings, message: strings[.passphraseForExport], confirm: true) { passphrase in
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
    let (controller, _) = lumigramListScreen(context: context, title: { $0[.yourKey] }) { strings, handle in
        var sections: [LumigramListSection] = []
        if let own = LumigramEncryptionEngine.ownKey(account: account) {
            var rows: [LumigramListSection.Row] = [
                .value(strings[.fingerprint], lumigramGroupedFingerprint(own.info.fingerprint)),
                .value(strings[.keyName], own.info.sharedUserId ?? own.info.userIds.first ?? ""),
            ]
            switch own.condition {
            case .usable, .missing:
                break
            case .expired:
                rows.append(.value(strings[.keyStatus], strings[.keyExpired]))
            case .unusable:
                rows.append(.value(strings[.keyStatus], strings[.keyUnusable]))
            }
            rows += [
                .button(strings[.sharePublicKey], destructive: false, {
                    share(context, items: [own.info.publicKey])
                }),
                .button(strings[.rotateKey], destructive: false, {
                    let rotate = { (leaked: Bool) in
                        // The new key's message is signed by this one, so contacts take it without a warning, unless
                        // this one may have leaked; this one stays to read older messages.
                        LumigramEncryptionEngine.createOwnKey(name: own.info.sharedUserId ?? "Lumigram", account: account, unvouched: leaked) { saved in
                            if !saved {
                                lumigramAlert(context, strings[.createKeyFailed])
                            }
                            handle.reload()
                        }
                    }
                    confirm(context, text: strings[.rotateKeyConfirm], destructive: strings[.rotateKey], other: (strings[.rotateKeyLeaked], { rotate(true) })) {
                        rotate(false)
                    }
                }),
                .button(strings[.exportPrivateKey], destructive: false, {
                    exportPrivateKey(context, strings: strings)
                }),
            ]
            var footer: String?
            if own.condition != .usable {
                footer = strings[.keyExpiredFooter]
            } else if !own.older.isEmpty {
                footer = strings[.olderKeys, ["count": "\(own.older.count)"]]
            }
            sections.append(LumigramListSection(header: strings[.yourKey], rows: rows, footer: footer))
            if own.condition != .usable {
                sections.append(LumigramListSection(header: nil, rows: [
                    .button(strings[.createKey], destructive: false, {
                        LumigramEncryptionEngine.createOwnKey(context: context) { saved in
                            if !saved {
                                lumigramAlert(context, strings[.createKeyFailed])
                            }
                            handle.reload()
                        }
                    }),
                ], footer: nil))
            }
        } else {
            sections.append(LumigramListSection(header: strings[.yourKey], rows: [
                .button(strings[.createKey], destructive: false, {
                    LumigramEncryptionEngine.createOwnKey(context: context) { saved in
                        if !saved {
                            lumigramAlert(context, strings[.createKeyFailed])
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
                lumigramAlert(context, strings[.syncFailed])
            } else if value {
                LumigramEncryptionEngine.pullSynced(sharedContext: context.sharedContext)
            } else {
                LumigramSyncKeychain.removeOwn(account: nil)
            }
            handle.reload()
        }
        sections.append(LumigramListSection(header: nil, rows: [
            .toggle(strings[.syncWithICloud], LumigramSettings.shared[.encryptionKeySync], { value in
                if value || LumigramEncryptionEngine.ownKey(account: account) == nil {
                    applySync(value)
                } else {
                    confirm(context, text: strings[.syncOffConfirm], destructive: strings[.turnOff], other: (strings[.exportFirst], {
                        exportPrivateKey(context, strings: strings)
                        handle.reload()
                    }), action: {
                        applySync(false)
                    })
                    handle.reload()
                }
            }),
        ], footer: strings[.syncFooter]))
        sections.append(LumigramListSection(header: strings[.useOwnKeyHeader], rows: [
            .button(strings[.importFromFile], destructive: false, {
                pickTextFile(context) { text in
                    importOwnKey(context, strings: strings, armored: text, reload: handle.reload)
                }
            }),
            .button(strings[.importFromClipboard], destructive: false, {
                if let text = UIPasteboard.general.string {
                    importOwnKey(context, strings: strings, armored: text, reload: handle.reload)
                }
            }),
        ], footer: strings[.importFooter]))
        if LumigramEncryptionEngine.ownKey(account: account) != nil {
            sections.append(LumigramListSection(header: nil, rows: [
                .button(strings[.removeKey], destructive: true, {
                    confirm(context, text: strings[.removeKeyConfirm], destructive: strings[.remove], other: (strings[.exportFirst], {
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

// MARK: Reset

/// Reset Encryption: asked once, then everything encryption keeps goes, for every signed-in account: own keys
/// (synced copies too, which deletes them on the user's other devices), contacts' keys and chats' states, the search
/// index, and decrypted copies. The user's other devices that sync encryption clear theirs too.
func lumigramConfirmResetEncryption(context: AccountContext, completion: @escaping () -> Void) {
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    confirm(context, text: strings[.resetConfirm], destructive: strings[.reset], action: {
        let _ = (context.sharedContext.activeAccountContexts
        |> take(1)
        |> deliverOnMainQueue).start(next: { _, accounts, _ in
            let contexts = accounts.map(\.1)
            var groups: [Int64: [Int64]] = [:]
            for account in contexts.map({ $0.account.peerId.toInt64() }) {
                groups[account] = LumigramEncryptionStore.shared(account: account).all.filter { $0.value.isGroup }.map { $0.key }
            }
            LumigramSyncKeychain.resetEverywhere(accounts: Array(groups.keys)) {
                lumigramClearDecrypted(contexts, stopping: groups)
                if !LumigramEncryptionEngine.removeAllOwnKeys() {
                    lumigramAlert(context, strings[.resetIncomplete])
                }
                completion()
            }
        })
    })
}

/// A reset made on another device cleared the chats chosen before it (`LumigramEncryptionStore.clear`): what this
/// device decrypted goes too, and the groups in `stopping` (by account) are no longer watched. Own keys stay: that
/// device removed the synced ones already, and a key made here since must stay.
func lumigramClearDecrypted(sharedContext: SharedAccountContext, stopping groups: [Int64: [Int64]]) {
    let _ = (sharedContext.activeAccountContexts
    |> take(1)
    |> deliverOnMainQueue).start(next: { _, accounts, _ in
        lumigramClearDecrypted(accounts.map(\.1), stopping: groups)
    })
}

private func lumigramClearDecrypted(_ contexts: [AccountContext], stopping groups: [Int64: [Int64]]) {
    for context in contexts {
        let account = context.account.peerId.toInt64()
        for group in groups[account] ?? [] {
            LumigramEncryptedGroups.stopWatching(account: account, group: group)
        }
        LumigramEncryptedMedia.remove(account: account, telegramAccount: context.account)
        LumigramShownMessages.shared.removeAccount(account)
    }
    LumigramEncryptionSearch.removeAll()
    LumigramEncryptionEngine.forgetDecrypted()
    for context in contexts {
        LumigramEncryption.lockChanged(account: context.account.peerId.toInt64())
    }
}

// MARK: A chat's encryption

/// A chat's one-line status: its lock's word, and why nothing is sent when it is encrypted but can't send now.
func lumigramStatusLine(account: Int64, chat: Int64, strings: LumigramStrings) -> String {
    guard let lock = LumigramEncryptionEngine.lockState(account: account, chat: chat) else {
        return ""
    }
    let text = strings.lock(lock)
    if LumigramEncryptionEngine.keyChangeWaiting(account: account, chat: chat) {
        return text + " · " + strings[.theirKeyChanged]
    }
    guard lock == .encrypted else {
        return text
    }
    let entry = LumigramEncryptionStore.shared(account: account).peer(chat)
    let isGroup = LumigramEncryptedGroups.isGroup(chat)
    switch LumigramEncryptionEngine.state(account: account, chat: chat) {
    case .on:
        return !isGroup && entry.verified ? text + " · " + strings[.verified] : text
    case .paused:
        return text + " · " + (entry.pending != nil ? strings[.theirKeyChanged] : strings[.pausedNotTrusted])
    case .unavailable:
        if entry.lost {
            return text + " · " + strings[.pausedKeysUnreadable]
        }
        return LumigramEncryptionEngine.ownKeyCondition(account: account) == .usable ? text : text + " · " + strings[.pausedOwnKey]
    case .missingKeys:
        return text + " · " + strings[.pausedNoReaders]
    case .off:
        return text
    }
}

/// The switch at the top of a chat's Privacy screen: the same as the lock in its top bar.
private func encryptionSwitch(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings, handle: LumigramListScreenHandle) -> LumigramListSection {
    let account = context.account.peerId.toInt64()
    let lock = LumigramEncryptionEngine.lockState(account: account, chat: peerId.toInt64()) ?? .notEncrypted
    return LumigramListSection(header: nil, rows: [
        .toggle(strings[.encryption], lock != .notEncrypted, { _ in
            lumigramToggleEncryption(context: context, peerId: peerId) {
                handle.reload()
            }
            handle.reload()
        }),
    ], footer: lumigramStatusLine(account: account, chat: peerId.toInt64(), strings: strings))
}

/// What needs the user now: a changed key waiting (strict mode), one that took over (going back is possible), or a
/// key strict mode waits on Trust for.
private func keyChangeSections(context: AccountContext, peer: Int64, entry: LumigramPeerKey, strings: LumigramStrings, handle: LumigramListScreenHandle) -> [LumigramListSection] {
    let store = LumigramEncryptionStore.shared(account: context.account.peerId.toInt64())
    let changed = {
        LumigramEncryptionEngine.forgetDecrypted()
        handle.reload()
    }
    var sections: [LumigramListSection] = []
    if let pending = entry.pending {
        if entry.key != nil {
            sections.append(LumigramListSection(header: strings[.keyChangedHeader], rows: [
                .value(strings[.newFingerprint], lumigramGroupedFingerprint(pending.fingerprint)),
                .button(strings[.useNewKey], destructive: false, {
                    store.update(peer) { LumigramEncryptionRules.useNewKey(&$0) }
                    changed()
                }),
                .button(strings[.keepCurrentKey], destructive: false, {
                    store.update(peer) { LumigramEncryptionRules.keepCurrentKey(&$0) }
                    changed()
                }),
            ], footer: entry.verified ? strings[.keyChangedVerifiedFooter] : strings[.keyChangedFooter]))
        } else {
            sections.append(LumigramListSection(header: strings[.keyRejectedHeader], rows: [
                .value(strings[.newFingerprint], lumigramGroupedFingerprint(pending.fingerprint)),
                .button(strings[.useThisKey], destructive: false, {
                    store.update(peer) { LumigramEncryptionRules.useNewKey(&$0) }
                    changed()
                }),
            ], footer: strings[.keyRejectedFooter]))
        }
    } else if entry.replaced != nil, let key = entry.key {
        sections.append(LumigramListSection(header: strings[.keyChangedHeader], rows: [
            .value(strings[.newFingerprint], lumigramGroupedFingerprint(key.fingerprint)),
            .button(strings[.keepPreviousKey], destructive: false, {
                store.update(peer) { LumigramEncryptionRules.keepPreviousKey(&$0) }
                changed()
            }),
        ], footer: nil))
    }
    if store.peer(peer).strict, entry.key != nil, !LumigramEncryptionRules.isTrusted(entry) {
        sections.append(LumigramListSection(header: nil, rows: [
            .button(strings[.trust], destructive: false, {
                store.update(peer) { LumigramEncryptionRules.trust(&$0) }
                changed()
            }),
        ], footer: strings[.strictFooter]))
    }
    return sections
}

/// Verify: compare the numbers by hand, scan each other's QR code, or compare emoji.
func lumigramVerifyScreen(context: AccountContext, peerId: EnginePeer.Id, changed: @escaping () -> Void) -> ViewController {
    let account = context.account.peerId.toInt64()
    let peer = peerId.toInt64()
    let store = LumigramEncryptionStore.shared(account: account)
    let (controller, _) = lumigramListScreen(context: context, title: { $0[.verify] }) { strings, handle in
        let entry = store.peer(peer)
        guard let key = entry.key, let own = LumigramEncryptionEngine.ownKey(account: account) else {
            return []
        }
        let code = (try? LumigramPGP.safetyCode(key.fingerprint, own.info.fingerprint)) ?? ""
        let done = {
            handle.reload()
            changed()
        }
        return [
            LumigramListSection(header: strings[.compareNumbers], rows: [
                .monospace(code),
                .button(entry.verified ? strings[.unmarkVerified] : strings[.markVerified], destructive: false, {
                    store.update(peer) {
                        $0.verified.toggle()
                        if $0.verified {
                            $0.replaced = nil
                        }
                    }
                    done()
                }),
            ], footer: strings[.verifyFooter]),
            LumigramListSection(header: nil, rows: [
                .button(strings[.scanQrCode], destructive: false, {
                    let secret = (try? LumigramPGP.Sas.noteSecret()) ?? ""
                    if !secret.isEmpty {
                        LumigramVerifySecrets.shared.issue(account: account, chat: peer, secret: secret, shown: own.info.fingerprint)
                    }
                    handle.push(LumigramVerifyScreen(context: context, code: code, secret: secret, verified: { scanned in
                        // The key compared is still theirs: a key that changed while the screen was open isn't marked.
                        guard store.peer(peer).key?.fingerprint == key.fingerprint else {
                            return
                        }
                        // One scan is enough: we mark them verified, and tell them with proof of the scan, so they
                        // can verify us with a tap.
                        store.update(peer) {
                            $0.verified = true
                            $0.replaced = nil
                        }
                        LumigramEncryptionEngine.sendVerifiedNotice(context: context, peerId: peerId, secret: scanned)
                        done()
                    }))
                }),
                .button(strings[.compareEmoji], destructive: false, {
                    if let session = LumigramSAS.begin(context: context, chat: peer) {
                        handle.push(LumigramSasScreen(context: context, session: session))
                    }
                }),
            ], footer: strings[.scanTellsThem]),
        ]
    }
    return controller
}

/// Advanced: strict mode, the keys, sending ours again, searching, and forgetting theirs.
private func lumigramEncryptionAdvancedScreen(context: AccountContext, peerId: EnginePeer.Id, changed: @escaping () -> Void) -> ViewController {
    let account = context.account.peerId.toInt64()
    let peer = peerId.toInt64()
    let ownChat = peer == account
    let isGroup = LumigramEncryptedGroups.isGroup(peer)
    let store = LumigramEncryptionStore.shared(account: account)
    let (controller, _) = lumigramListScreen(context: context, title: { $0[.advanced] }) { strings, handle in
        let entry = store.peer(peer)
        let own = LumigramEncryptionEngine.ownKey(account: account)
        let done = {
            handle.reload()
            changed()
        }
        var sections: [LumigramListSection] = []
        if !ownChat {
            sections.append(LumigramListSection(header: nil, rows: [
                .toggle(strings[.strictMode], entry.strict, { value in
                    store.update(peer) { $0.strict = value }
                    LumigramEncryptionEngine.forgetDecrypted()
                    done()
                }),
            ], footer: strings[.strictFooter]))
        }
        var keys: [LumigramListSection.Row] = []
        if !isGroup, !ownChat, let key = entry.key {
            keys.append(.value(strings[.theirFingerprint], lumigramGroupedFingerprint(key.fingerprint)))
            if let previous = entry.vouchedFrom {
                keys.append(.value(strings[.tookOverFrom], lumigramGroupedFingerprint(previous)))
            }
        }
        if let own {
            keys.append(.value(strings[.yourFingerprint], lumigramGroupedFingerprint(own.info.fingerprint)))
        }
        if own?.condition == .usable, entry.enabled, !ownChat {
            keys.append(.button(strings[.sendKeyAgain], destructive: false, {
                LumigramEncryptionEngine.sendKey(context: context, peerId: peerId, force: true)
                done()
            }))
        }
        if !keys.isEmpty {
            sections.append(LumigramListSection(header: strings[.keyDetails], rows: keys, footer: nil))
        }
        if entry.enabled, LumigramEncryptionSearch.isOn {
            sections.append(LumigramListSection(header: nil, rows: [
                .disclosure(strings[.searchEncrypted], label: "", {
                    handle.push(lumigramEncryptionSearchScreen(context: context, chat: peerId))
                }),
            ], footer: nil))
        }
        if !isGroup, !ownChat, entry.key != nil || entry.pending != nil || entry.lost {
            sections.append(LumigramListSection(header: nil, rows: [
                .button(strings[.forgetTheirKey], destructive: true, {
                    confirm(context, text: strings[.forgetConfirm], destructive: strings[.forget], action: {
                        store.update(peer) { LumigramEncryptionRules.forget(&$0) }
                        LumigramEncryptedMedia.remove(account: account, chat: peer, telegramAccount: context.account)
                        LumigramEncryptionSearch.removeChat(account: account, chat: peer)
                        LumigramEncryptionEngine.forgetDecrypted()
                        done()
                    })
                }),
            ], footer: strings[.forgetFooter]))
        }
        return sections
    }
    return controller
}

/// A group's encryption: the switch, and who can't read it (Trust there counts in every chat with them).
private func groupEncryptionSections(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings, handle: LumigramListScreenHandle, names: [Int64: String]) -> [LumigramListSection] {
    let account = context.account.peerId.toInt64()
    let group = peerId.toInt64()
    let store = LumigramEncryptionStore.shared(account: account)
    let entry = store.peer(group)
    var sections = [encryptionSwitch(context: context, peerId: peerId, strings: strings, handle: handle)]
    if entry.enabled {
        // Who can read it, not only who can't: the server supplies the member list, so a reader it added shows here.
        let leftOut = LumigramEncryptedGroups.membersLeftOut(account: account, group: group)
        let readers = (LumigramEncryptedGroups.members(account: account, group: group) ?? []).filter { !leftOut.contains($0) }
        if !readers.isEmpty {
            sections.append(LumigramListSection(header: strings[.canReadHeader], rows: readers.map { member -> LumigramListSection.Row in
                let memberEntry = store.peer(member)
                return .disclosure(names[member] ?? "", label: memberEntry.verified ? strings[.verified] : "", {
                    handle.push(lumigramChatPrivacyScreen(context: context, peerId: EnginePeer.Id(member)))
                })
            }, footer: nil))
        }
        if !leftOut.isEmpty {
            sections.append(LumigramListSection(header: strings[.cantReadHeader], rows: leftOut.map { member -> LumigramListSection.Row in
                let memberEntry = store.peer(member)
                if memberEntry.key != nil, !LumigramEncryptionRules.isTrusted(memberEntry) {
                    return .disclosure(names[member] ?? "", label: strings[.trust], {
                        store.update(member) { LumigramEncryptionRules.trust(&$0) }
                        LumigramEncryptionEngine.forgetDecrypted()
                        handle.reload()
                    })
                }
                return .disclosure(names[member] ?? "", label: "", {
                    handle.push(lumigramChatPrivacyScreen(context: context, peerId: EnginePeer.Id(member)))
                })
            }, footer: nil))
        }
    }
    sections.append(LumigramListSection(header: nil, rows: [
        .disclosure(strings[.advanced], label: "", {
            handle.push(lumigramEncryptionAdvancedScreen(context: context, peerId: peerId, changed: { handle.reload() }))
        }),
    ], footer: nil))
    return sections
}

/// A chat's Privacy screen: its encryption (the switch, Verify, Advanced; for a group who can read it), then Invisible
/// Ink and Hide Previews.
func lumigramChatPrivacyScreen(context: AccountContext, peerId: EnginePeer.Id) -> ViewController {
    let account = context.account.peerId.toInt64()
    let peer = peerId.toInt64()
    let ownChat = peer == account
    let store = LumigramEncryptionStore.shared(account: account)
    var names: [Int64: String] = [:]
    let (controller, handle) = lumigramListScreen(context: context, title: { $0[.privacyHeader] }) { strings, handle in
        if LumigramEncryptedGroups.isGroup(peer) {
            return groupEncryptionSections(context: context, peerId: peerId, strings: strings, handle: handle, names: names) + lumigramChatOptionsSections(context: context, peerId: peerId, strings: strings, handle: handle)
        }
        let entry = store.peer(peer)
        var sections = [encryptionSwitch(context: context, peerId: peerId, strings: strings, handle: handle)]
        sections += keyChangeSections(context: context, peer: peer, entry: entry, strings: strings, handle: handle)
        var rows: [LumigramListSection.Row] = []
        if entry.key != nil, !ownChat, LumigramEncryptionEngine.ownKey(account: account) != nil {
            rows.append(.disclosure(strings[.verify], label: entry.verified ? strings[.verified] : "", {
                handle.push(lumigramVerifyScreen(context: context, peerId: peerId, changed: { handle.reload() }))
            }))
        }
        rows.append(.disclosure(strings[.advanced], label: "", {
            handle.push(lumigramEncryptionAdvancedScreen(context: context, peerId: peerId, changed: { handle.reload() }))
        }))
        sections.append(LumigramListSection(header: nil, rows: rows, footer: nil))
        sections += lumigramChatOptionsSections(context: context, peerId: peerId, strings: strings, handle: handle)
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
    let (controller, handle) = lumigramListScreen(context: context, title: { $0[.contactsKeys] }) { strings, handle in
        let peers = store.all.filter { $0.value.key != nil || $0.value.pending != nil }.sorted { (names[$0.key] ?? "") < (names[$1.key] ?? "") }
        guard !peers.isEmpty else {
            return [LumigramListSection(header: nil, rows: [], footer: strings[.noContactsKeys])]
        }
        return [LumigramListSection(header: nil, rows: peers.map { peer, entry -> LumigramListSection.Row in
            let label = entry.pending != nil ? strings[.keyChanged] : (entry.verified ? strings[.verified] : strings[.unverified])
            return .disclosure(names[peer] ?? "\(EnginePeer.Id(peer).id._internalGetInt64Value())", label: label, {
                handle.push(lumigramChatPrivacyScreen(context: context, peerId: EnginePeer.Id(peer)))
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

/// The Privacy row on a profile: the chat's encryption and the per-chat switches that are on; a tap opens its Privacy
/// screen.
func lumigramPrivacyInfoRow(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings) -> LumigramInfoRow? {
    let account = context.account.peerId.toInt64()
    guard LumigramEncryptionEngine.lockState(account: account, chat: peerId.toInt64()) != nil else {
        return nil
    }
    let text = ([lumigramStatusLine(account: account, chat: peerId.toInt64(), strings: strings)] + lumigramChatOptionNames(account: account, chat: peerId.toInt64(), strings: strings)).joined(separator: " · ")
    return LumigramInfoRow(label: strings[.privacyHeader], text: text, copyable: false, action: {
        lumigramPush(context, lumigramChatPrivacyScreen(context: context, peerId: peerId))
    })
}
