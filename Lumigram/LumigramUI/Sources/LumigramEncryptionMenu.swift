import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ContextUI
import ChatPresentationInterfaceState
import TelegramPresentationData
import AppBundle
import PresentationDataUtils
import LumigramCore
import LumigramPGP
import LumigramText

private func menuItem(_ title: String, icon: String, action: @escaping () -> Void) -> ContextMenuItem {
    return .action(ContextMenuActionItem(text: title, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: icon), color: theme.actionSheet.primaryTextColor)
    }, action: { _, f in
        f(.default)
        action()
    }))
}

private func signerNote(_ signer: LumigramEncryptionEngine.Signer, strings: LumigramStrings) -> String {
    switch signer {
    case .partner:
        return strings[.signedByPartner]
    case .partnerUnaddressed:
        return strings[.signedByPartnerUnaddressed]
    case .readdressed:
        return strings[.readdressed]
    case .own:
        return strings[.signedByYou]
    case .newKey:
        return strings[.signedByNewKey]
    case .notTrusted:
        return strings[.signedByUntrusted]
    case .unsigned:
        return strings[.notSigned]
    case .other:
        return strings[.signedByOther]
    case .bad:
        return strings[.badSignature]
    case .forwardedAuthor:
        return strings[.signedByForwardAuthor]
    case .forwardedUnchecked:
        return strings[.forwardUnchecked]
    }
}

/// Encryption Info: what the signature says, then whether it is post-quantum and whom it was encrypted to (and, in
/// a group, which members it wasn't), so someone left out stays visible after the toast at sending is gone.
private func showInfo(_ context: AccountContext, note: String, chat: Int64, details: LumigramEncryptionEngine.Details?) {
    let account = context.account.peerId.toInt64()
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    guard let details else {
        lumigramAlert(context, note)
        return
    }
    let store = LumigramEncryptionStore.shared(account: account)
    let own = LumigramEncryptionEngine.ownKey(account: account)
    let ownFingerprints = Set([own?.info.fingerprint].compactMap { $0 } + (own?.older.map(\.fingerprint) ?? []))
    var named: [Int64] = []
    var includesUs = false
    var unknown = 0
    for fingerprint in details.recipients {
        if ownFingerprints.contains(fingerprint) {
            includesUs = true
        } else if let peer = store.all.first(where: { _, entry in
            entry.key?.fingerprint == fingerprint || entry.retiredKeys.contains { $0.fingerprint == fingerprint } || entry.replaced?.fingerprint == fingerprint
        })?.key {
            named.append(peer)
        } else {
            unknown += 1
        }
    }
    let leftOut = LumigramEncryptedGroups.isGroup(chat) ? (LumigramEncryptedGroups.members(account: account, group: chat) ?? []).filter { !named.contains($0) } : []
    let ids = Set(named + leftOut).map { EnginePeer.Id($0) }
    let _ = (context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
    |> deliverOnMainQueue).start(next: { peers in
        let name = { (id: Int64) -> String in
            return peers[EnginePeer.Id(id)].flatMap { $0?.compactDisplayTitle } ?? "\(EnginePeer.Id(id).id._internalGetInt64Value())"
        }
        var lines = [note]
        if details.quantumSafe {
            lines.append(strings[.quantumSafe])
        }
        var to = named.map(name)
        if includesUs {
            to.append(strings[.you])
        }
        if unknown > 0 {
            to.append("+\(unknown)")
        }
        if !to.isEmpty {
            lines.append(strings[.encryptedTo, ["names": to.joined(separator: ", ")]])
        }
        if !leftOut.isEmpty {
            lines.append(strings[.notEncryptedTo, ["names": leftOut.map(name).joined(separator: ", ")]])
        }
        lumigramAlert(context, lines.joined(separator: "\n"))
    })
}

/// Our items in a message's menu: Suggest Replies where the user can reply (`interfaceInteraction` is given then), and
/// the encryption items.
public func lumigramMessageActions(context: AccountContext, message: EngineRawMessage, interfaceInteraction: ChatPanelInterfaceInteraction?) -> [ContextMenuItem] {
    return (lumigramSuggestRepliesItem(context: context, message: message, interfaceInteraction: interfaceInteraction).map { [$0] } ?? []) + encryptionActions(context: context, message: message)
}

/// For an encrypted message, copying the decrypted text and what its lock means; for encrypted media, what its lock
/// means, or decrypting an OpenPGP file on request; for a key message, turning encryption on with it, or opening the
/// chat's Privacy screen when it changed; for a key pasted by hand, adding it.
private func encryptionActions(context: AccountContext, message: EngineRawMessage) -> [ContextMenuItem] {
    let chat = message.id.peerId
    guard LumigramEncryptionEngine.isEncryptableChat(chat.toInt64()) else {
        return []
    }
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    let account = context.account.peerId.toInt64()
    let incoming = message.flags.contains(.Incoming)
    let shown = LumigramEncryption.Message(text: message.text, account: account, chat: chat.toInt64(), author: message.author?.id.toInt64(), incoming: incoming, trustedSender: message.forwardInfo == nil && !message.attributes.contains(where: { $0 is InlineBotMessageAttribute }), stableId: message.stableId, id: message.id.id, origin: LumigramEncryptionEngine.origin(message))
    switch LumigramEncryptedMedia.status(message, context: context) {
    case let .decrypted(trusted):
        let record = LumigramEncryptedMedia.record(message, context: context)
        var items = [
            menuItem(strings[.encryptionInfo], icon: "Chat/Context Menu/Info") {
                let note = record.map { signerNote(LumigramEncryptedMedia.signer($0, message: message, account: account), strings: strings) } ?? (trusted ? (incoming ? strings[.signedByPartner] : strings[.signedByYou]) : strings[.signedByOther])
                showInfo(context, note: note, chat: chat.toInt64(), details: record.map { LumigramEncryptionEngine.Details(quantumSafe: $0.quantumSafe ?? false, recipients: $0.recipients ?? []) })
            },
        ]
        if let text = record?.text {
            items.insert(menuItem(strings[.copyDecrypted], icon: "Chat/Context Menu/Copy") {
                lumigramCopyLocally(text)
            }, at: 0)
        }
        return items
    case .canDecrypt:
        return [
            menuItem(strings[.decryptFile], icon: "Chat/Context Menu/Lock") {
                LumigramEncryptedMedia.decryptNow(message, context: context)
            },
        ]
    case .decrypting:
        return [
            menuItem(strings[.decrypting], icon: "Chat/Context Menu/Info") {},
        ]
    case let .failed(code):
        return [
            menuItem(strings[.encryptionInfo], icon: "Chat/Context Menu/Info") {
                lumigramAlert(context, strings.notDecrypted(code))
            },
            menuItem(strings[.decryptFile], icon: "Chat/Context Menu/Lock") {
                LumigramEncryptedMedia.decryptNow(message, context: context)
            },
        ]
    case .notEncryptedFile:
        break
    }
    // Their request to compare emoji: answering it is the user's choice.
    let sasText: String? = {
        if LumigramEncryption.isMessage(message.text), case let .decrypted(text, signer, _) = LumigramEncryptionEngine.outcome(shown), signer.isTrusted {
            return text
        }
        return message.text
    }()
    if incoming, message.forwardInfo == nil, message.author?.id == chat, let sasText, let sas = LumigramSAS.Message.parse(sasText), sas.kind == .start, LumigramSAS.isOffered(account: account, chat: chat.toInt64()) {
        return [
            menuItem(strings[.compareEmoji], icon: "Chat/Context Menu/Lock") {
                if let session = LumigramSAS.accept(context: context, chat: chat.toInt64(), start: sas) {
                    lumigramPush(context, LumigramSasScreen(context: context, session: session))
                }
            },
        ]
    }
    if LumigramEncryption.isMessage(message.text) || LumigramEncryption.isClearsigned(message.text) {
        let outcome: LumigramEncryptionEngine.Outcome? = LumigramEncryption.isClearsigned(message.text) ? LumigramEncryptionEngine.clearsignedOutcome(shown) : LumigramEncryptionEngine.outcome(shown)
        // "They verified your key": one tap verifies theirs (they showed us their code).
        let noticeText: String? = {
            if case let .decrypted(text, _, _)? = outcome, LumigramEncryption.isMessage(message.text) {
                return text
            }
            return LumigramEncryption.isClearsigned(message.text) ? message.text : nil
        }()
        if let noticeText, let notice = LumigramEncryptionEngine.verifiedNotice(noticeText, message: shown), notice.incoming, notice.proven, !LumigramEncryptionStore.shared(account: account).peer(chat.toInt64()).verified {
            return [
                menuItem(strings[.verify], icon: "Chat/Context Menu/Lock") {
                    // Checked again at the tap: still proven by our QR code's secret, for the key still in use.
                    guard LumigramEncryptionEngine.verifiedNotice(noticeText, message: shown)?.proven == true else {
                        return
                    }
                    LumigramVerifySecrets.shared.use(account: account, chat: chat.toInt64())
                    LumigramEncryptionStore.shared(account: account).update(chat.toInt64()) {
                        $0.verified = true
                        $0.replaced = nil
                    }
                    LumigramEncryptionEngine.forgetDecrypted()
                },
            ]
        }
        switch outcome {
        case let .decrypted(text, signer, _)?:
            var items = [
                menuItem(strings[.encryptionInfo], icon: "Chat/Context Menu/Info") {
                    showInfo(context, note: signerNote(signer, strings: strings), chat: chat.toInt64(), details: LumigramEncryptionEngine.details(message.text))
                },
            ]
            if LumigramEncryption.isMessage(message.text) {
                items.insert(menuItem(strings[.copyDecrypted], icon: "Chat/Context Menu/Copy") {
                    lumigramCopyLocally(text)
                }, at: 0)
            }
            return items
        case let .failed(code)?:
            return [
                menuItem(strings[.encryptionInfo], icon: "Chat/Context Menu/Info") {
                    lumigramAlert(context, strings.notDecrypted(code))
                },
            ]
        case nil:
            return []
        }
    }
    if let pasted = LumigramEncryptionEngine.pastedKey(shown), let author = message.author?.id {
        let owner = LumigramEncryptedGroups.isGroup(chat.toInt64()) ? author.toInt64() : chat.toInt64()
        guard LumigramEncryptionStore.shared(account: account).peer(owner).key?.fingerprint != pasted.fingerprint else {
            return []
        }
        return [
            menuItem(strings[.addThisKey], icon: "Chat/Context Menu/Add") {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: strings[.addKeyConfirm, ["name": pasted.sharedUserId ?? lumigramGroupedFingerprint(pasted.fingerprint)]], actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: strings[.add], action: {
                        LumigramEncryptionStore.shared(account: account).update(owner) { entry in
                            let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: pasted.fingerprint, publicKey: pasted.publicKey, messageId: message.id.id, space: LumigramEncryptionEngine.idSpace(message.id.peerId.toInt64()))
                        }
                        lumigramPush(context, lumigramChatPrivacyScreen(context: context, peerId: EnginePeer.Id(owner)))
                    }),
                ]), on: .root)
            },
        ]
    }
    guard let info = LumigramEncryptionEngine.partnerKey(shown) else {
        return []
    }
    let isGroup = LumigramEncryptedGroups.isGroup(chat.toInt64())
    let owner = isGroup ? (message.author?.id ?? chat) : chat
    let store = LumigramEncryptionStore.shared(account: account)
    let entry = store.peer(owner.toInt64())
    var items: [ContextMenuItem] = []
    let current = entry.key?.fingerprint == info.fingerprint
    if !isGroup, current, LumigramEncryptionEngine.lockState(account: account, chat: chat.toInt64()) == .notEncrypted {
        // Their key, with encryption off here: nothing is sent unless the user asks.
        items.append(menuItem(strings[.encryptThisChat], icon: "Chat/Context Menu/Lock") {
            lumigramToggleEncryption(context: context, peerId: chat)
        })
    }
    if current, !isGroup, entry.key != nil, LumigramEncryptionEngine.ownKey(account: account) != nil {
        items.append(menuItem(strings[.verify], icon: "Chat/Context Menu/Info") {
            lumigramPush(context, lumigramVerifyScreen(context: context, peerId: owner, changed: {}))
        })
    }
    if current, entry.replaced != nil {
        items.append(menuItem(strings[.keepPreviousKey], icon: "Chat/Context Menu/Lock") {
            store.update(owner.toInt64()) { LumigramEncryptionRules.keepPreviousKey(&$0) }
            LumigramEncryptionEngine.forgetDecrypted()
        })
    }
    items.append(menuItem(strings[.encryption], icon: "Chat/Context Menu/Info") {
        lumigramPush(context, lumigramChatPrivacyScreen(context: context, peerId: owner))
    })
    return items
}
