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

private func menuItem(_ title: String, icon: String, action: @escaping () -> Void) -> ContextMenuItem {
    return .action(ContextMenuActionItem(text: title, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: icon), color: theme.actionSheet.primaryTextColor)
    }, action: { _, f in
        f(.default)
        action()
    }))
}

/// Our items in a message's menu: for an encrypted message, copying the decrypted text and what its lock means;
/// for their key message, turning encryption on with it, or opening the chat's encryption screen when it changed.
public func lumigramMessageActions(context: AccountContext, message: EngineRawMessage) -> [ContextMenuItem] {
    let chat = message.id.peerId
    guard LumigramSettings.shared[.encryptedMessages], chat.namespace == Namespaces.Peer.CloudUser else {
        return []
    }
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    let account = context.account.peerId.toInt64()
    let incoming = message.flags.contains(.Incoming)
    let shown = LumigramEncryption.Message(text: message.text, account: account, chat: chat.toInt64(), author: message.author?.id.toInt64(), incoming: incoming, trustedSender: message.forwardInfo == nil && !message.attributes.contains(where: { $0 is InlineBotMessageAttribute }) && (message.author as? TelegramUser)?.botInfo == nil, stableId: message.stableId, id: message.id.id)
    if LumigramEncryption.isMessage(message.text) {
        let outcome = LumigramEncryptionEngine.outcome(shown)
        switch outcome {
        case let .decrypted(text, signer):
            let note: String
            switch signer {
            case .partner:
                note = strings.signedByPartner
            case .partnerUnaddressed:
                note = strings.signedByPartnerUnaddressed
            case .readdressed:
                note = strings.readdressed
            case .own:
                note = strings.signedByYou
            case .newKey:
                note = strings.signedByNewKey
            case .unsigned:
                note = strings.notSigned
            case .other:
                note = strings.signedByOther
            case .bad:
                note = strings.badSignature
            }
            return [
                menuItem(strings.copyDecrypted, icon: "Chat/Context Menu/Copy") {
                    lumigramCopyLocally(text)
                },
                menuItem(strings.encryptionInfo, icon: "Chat/Context Menu/Info") {
                    lumigramAlert(context, note)
                },
            ]
        case let .failed(code):
            return [
                menuItem(strings.encryptionInfo, icon: "Chat/Context Menu/Info") {
                    lumigramAlert(context, strings.notDecrypted(code))
                },
            ]
        }
    }
    guard let info = LumigramEncryptionEngine.partnerKey(shown) else {
        return []
    }
    let entry = LumigramEncryptionStore.shared(account: account).peer(chat.toInt64())
    if entry.key?.fingerprint == info.fingerprint, !entry.enabled, LumigramEncryptionEngine.ownKey(account: account)?.condition == .usable {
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
