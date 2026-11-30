import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import ContextUI
import TelegramPresentationData
import AppBundle
import PresentationDataUtils
import LumigramCore
import LumigramPGP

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
        return strings.signedByPartner
    case .partnerUnaddressed:
        return strings.signedByPartnerUnaddressed
    case .readdressed:
        return strings.readdressed
    case .own:
        return strings.signedByYou
    case .newKey:
        return strings.signedByNewKey
    case .unsigned:
        return strings.notSigned
    case .other:
        return strings.signedByOther
    case .bad:
        return strings.badSignature
    }
}

/// Our items in a message's menu: for an encrypted message, copying the decrypted text and what its lock means; for
/// encrypted media, what its lock means, or decrypting an OpenPGP file on request; for a key message, turning
/// encryption on with it, or opening the chat's encryption screen when it changed; for a key pasted by hand, adding it.
public func lumigramMessageActions(context: AccountContext, message: EngineRawMessage) -> [ContextMenuItem] {
    let chat = message.id.peerId
    guard LumigramEncryptionEngine.isEncryptableChat(chat.toInt64()) else {
        return []
    }
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    let account = context.account.peerId.toInt64()
    let incoming = message.flags.contains(.Incoming)
    let shown = LumigramEncryption.Message(text: message.text, account: account, chat: chat.toInt64(), author: message.author?.id.toInt64(), incoming: incoming, trustedSender: message.forwardInfo == nil && !message.attributes.contains(where: { $0 is InlineBotMessageAttribute }), stableId: message.stableId, id: message.id.id)
    switch LumigramEncryptedMedia.status(message, context: context) {
    case let .decrypted(trusted):
        return [
            menuItem(strings.encryptionInfo, icon: "Chat/Context Menu/Info") {
                lumigramAlert(context, trusted ? (incoming ? strings.signedByPartner : strings.signedByYou) : strings.signedByOther)
            },
        ]
    case .canDecrypt:
        return [
            menuItem(strings.decryptFile, icon: "Chat/Context Menu/Lock") {
                LumigramEncryptedMedia.decryptNow(message, context: context)
            },
        ]
    case .decrypting:
        return [
            menuItem(strings.decrypting, icon: "Chat/Context Menu/Info") {},
        ]
    case let .failed(code):
        return [
            menuItem(strings.encryptionInfo, icon: "Chat/Context Menu/Info") {
                lumigramAlert(context, strings.notDecrypted(code))
            },
            menuItem(strings.decryptFile, icon: "Chat/Context Menu/Lock") {
                LumigramEncryptedMedia.decryptNow(message, context: context)
            },
        ]
    case .notEncryptedFile:
        break
    }
    if LumigramEncryption.isMessage(message.text) || LumigramEncryption.isClearsigned(message.text) {
        let outcome: LumigramEncryptionEngine.Outcome? = LumigramEncryption.isClearsigned(message.text) ? LumigramEncryptionEngine.clearsignedOutcome(shown) : LumigramEncryptionEngine.outcome(shown)
        switch outcome {
        case let .decrypted(text, signer)?:
            var items = [
                menuItem(strings.encryptionInfo, icon: "Chat/Context Menu/Info") {
                    lumigramAlert(context, signerNote(signer, strings: strings))
                },
            ]
            if LumigramEncryption.isMessage(message.text) {
                items.insert(menuItem(strings.copyDecrypted, icon: "Chat/Context Menu/Copy") {
                    lumigramCopyLocally(text)
                }, at: 0)
            }
            return items
        case let .failed(code)?:
            return [
                menuItem(strings.encryptionInfo, icon: "Chat/Context Menu/Info") {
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
            menuItem(strings.addThisKey, icon: "Chat/Context Menu/Add") {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: strings.addKeyConfirm(pasted.sharedUserId ?? lumigramGroupedFingerprint(pasted.fingerprint)), actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: strings.add, action: {
                        LumigramEncryptionStore.shared(account: account).update(owner) { entry in
                            let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: pasted.fingerprint, publicKey: pasted.publicKey, messageId: message.id.id)
                        }
                        lumigramPush(context, lumigramChatEncryptionScreen(context: context, peerId: EnginePeer.Id(owner)))
                    }),
                ]), on: .root)
            },
        ]
    }
    guard let info = LumigramEncryptionEngine.partnerKey(shown) else {
        return []
    }
    let entry = LumigramEncryptionStore.shared(account: account).peer(chat.toInt64())
    if entry.key?.fingerprint == info.fingerprint, !entry.enabled, LumigramEncryptionEngine.turnOnAction(account: account, chat: chat.toInt64()) != nil {
        return [
            menuItem(strings.turnOnEncryption, icon: "Chat/Context Menu/Lock") {
                lumigramConfirmTurnOn(context: context, peerId: chat)
            },
        ]
    }
    if entry.pending != nil || entry.lost {
        return [
            menuItem(strings.encryption, icon: "Chat/Context Menu/Info") {
                lumigramPush(context, lumigramChatEncryptionScreen(context: context, peerId: chat))
            },
        ]
    }
    return []
}
