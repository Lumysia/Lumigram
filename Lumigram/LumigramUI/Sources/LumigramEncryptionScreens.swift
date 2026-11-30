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
                            lumigramAlert(context, strings.keyImported)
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
            sections.append(LumigramListSection(header: strings.yourKey, rows: [
                .value(strings.fingerprint, lumigramGroupedFingerprint(own.info.fingerprint)),
                .value(strings.keyName, own.info.userIds.first ?? ""),
                .button(strings.sharePublicKey, destructive: false, {
                    share(context, items: [own.info.publicKey])
                }),
                .button(strings.exportPrivateKey, destructive: false, {
                    exportPrivateKey(context, strings: strings)
                }),
            ], footer: nil))
        } else {
            sections.append(LumigramListSection(header: strings.yourKey, rows: [
                .button(strings.createKey, destructive: false, {
                    LumigramEncryptionEngine.ensureOwnKey(context: context) {
                        handle.reload()
                    }
                }),
            ], footer: nil))
        }
        sections.append(LumigramListSection(header: nil, rows: [
            .toggle(strings.syncWithICloud, LumigramSettings.shared[.encryptionKeySync], { value in
                LumigramSettings.shared[.encryptionKeySync] = value
                LumigramOwnKey.applySyncSetting(account: account)
                handle.reload()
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
                        let _ = LumigramEncryptionEngine.setOwnKey(nil, account: account)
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

private func peerStatus(_ entry: LumigramPeerKey, strings: LumigramStrings) -> String {
    if entry.pending != nil {
        return strings.encryptionPausedShort
    } else if entry.key != nil && !entry.sendUnencrypted {
        return entry.verified ? strings.encryptionOnVerified : strings.encryptionOn
    } else if entry.key == nil && entry.enabled {
        return strings.encryptionWaiting
    }
    return strings.encryptionOff
}

func lumigramChatEncryptionScreen(context: AccountContext, peerId: EnginePeer.Id) -> ViewController {
    let account = context.account.peerId.toInt64()
    let peer = peerId.toInt64()
    let store = LumigramEncryptionStore.shared(account: account)
    let (controller, _) = lumigramListScreen(context: context, title: { $0.encryption }) { strings, handle in
        let entry = store.peer(peer)
        let own = LumigramEncryptionEngine.ownKey(account: account)
        var sections: [LumigramListSection] = []
        var statusRows: [LumigramListSection.Row] = [.value(strings.encryptionStatus, peerStatus(entry, strings: strings))]
        if own != nil, entry.sentOwnKey == nil {
            statusRows.append(.button(strings.turnOn, destructive: false, {
                LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
                handle.reload()
            }))
            sections.append(LumigramListSection(header: nil, rows: statusRows, footer: strings.turnOnFooter))
        } else {
            sections.append(LumigramListSection(header: nil, rows: statusRows, footer: nil))
        }
        if let pending = entry.pending {
            sections.append(LumigramListSection(header: strings.keyChangedHeader, rows: [
                .value(strings.newFingerprint, lumigramGroupedFingerprint(pending.fingerprint)),
                .button(strings.useNewKey, destructive: false, {
                    store.update(peer) { entry in
                        if let old = entry.key?.fingerprint {
                            entry.retired.append(old)
                        }
                        entry.key = entry.pending
                        entry.pending = nil
                        entry.verified = false
                    }
                    LumigramEncryptionEngine.forgetDecrypted()
                    handle.reload()
                }),
            ], footer: entry.verified ? strings.keyChangedVerifiedFooter : strings.keyChangedFooter))
        }
        if let key = entry.key, let own {
            let code = (try? LumigramPGP.safetyCode(key.fingerprint, own.info.fingerprint)) ?? ""
            sections.append(LumigramListSection(header: strings.verifyHeader, rows: [
                .monospace(code),
                .value(strings.theirFingerprint, lumigramGroupedFingerprint(key.fingerprint)),
                .value(strings.yourFingerprint, lumigramGroupedFingerprint(own.info.fingerprint)),
                .button(entry.verified ? strings.unmarkVerified : strings.markVerified, destructive: false, {
                    store.update(peer) { $0.verified.toggle() }
                    handle.reload()
                }),
            ], footer: strings.verifyFooter))
        }
        if entry.key != nil {
            sections.append(LumigramListSection(header: nil, rows: [
                .toggle(strings.sendUnencrypted, entry.sendUnencrypted, { value in
                    store.update(peer) { $0.sendUnencrypted = value }
                    handle.reload()
                }),
            ], footer: strings.sendUnencryptedFooter))
        }
        var otherRows: [LumigramListSection.Row] = []
        if own != nil, entry.sentOwnKey != nil {
            otherRows.append(.button(strings.sendKeyAgain, destructive: false, {
                LumigramEncryptionEngine.sendKey(context: context, peerId: peerId)
                handle.reload()
            }))
        }
        if entry.key != nil || entry.enabled {
            otherRows.append(.button(strings.forgetTheirKey, destructive: true, {
                store.update(peer) { $0 = LumigramPeerKey() }
                LumigramEncryptionEngine.forgetDecrypted()
                handle.reload()
            }))
        }
        if !otherRows.isEmpty {
            sections.append(LumigramListSection(header: nil, rows: otherRows, footer: nil))
        }
        return sections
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
    guard LumigramSettings.shared[.encryptedMessages], peerId.namespace == Namespaces.Peer.CloudUser, peerId != context.account.peerId else {
        return nil
    }
    let entry = LumigramEncryptionStore.shared(account: context.account.peerId.toInt64()).peer(peerId.toInt64())
    var text = peerStatus(entry, strings: strings)
    if entry.key == nil && !entry.enabled {
        text += " · " + strings.turnOn
    }
    return LumigramInfoRow(label: strings.encryption, text: text, copyable: false, action: {
        lumigramPush(context, lumigramChatEncryptionScreen(context: context, peerId: peerId))
    })
}
