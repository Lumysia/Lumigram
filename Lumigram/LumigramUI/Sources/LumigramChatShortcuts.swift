import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AppBundle
import UndoUI
import LumigramCore
import LumigramText

/// Whether a forward of these messages starts with sender names hidden. Hiding names on a rich-text message takes
/// Premium, as in the forward options menu.
public func lumigramForwardsWithoutNames(context: AccountContext, messages: [EngineRawMessage]) -> Bool {
    return LumigramSettings.shared[.forwardWithoutNames] && (context.isPremium || !messages.contains { $0.richText != nil })
}

/// "Forward to Saved Messages" for a message's menu: forwards at once, with the sender shown, and says so like a
/// forward picked in the chat list does.
public func lumigramForwardToSavedItem(context: AccountContext, messages: [EngineRawMessage]) -> [ContextMenuItem] {
    let accountPeerId = context.account.peerId
    guard !messages.isEmpty, !messages.contains(where: { $0.id.peerId == accountPeerId }) else {
        return []
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = LumigramStrings(presentationData.strings)
    return [.action(ContextMenuActionItem(text: strings[.forwardToSaved, ["chat": presentationData.strings.DialogList_SavedMessages]], icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.actionSheet.primaryTextColor)
    }, action: { _, f in
        f(.dismissWithoutContent)
        let forwards = messages.map { message -> EnqueueMessage in
            return .forward(source: message.id, threadId: nil, grouping: .auto, attributes: [], correlationId: nil)
        }
        let _ = enqueueMessages(account: context.account, peerId: accountPeerId, messages: forwards).startStandalone()
        let text = messages.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_SavedMessages_One : presentationData.strings.Conversation_ForwardTooltip_SavedMessages_Many
        context.sharedContext.presentGlobalController(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: true, text: text), elevatedLayout: false, position: .top, animateInAsReplacement: true, action: { action in
            guard case .info = action else {
                return false
            }
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId))
            |> deliverOnMainQueue).startStandalone(next: { peer in
                guard let peer, let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
                    return
                }
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
            })
            return true
        }), nil)
    }))]
}

/// "Jump to First Message" for a chat's menu, when that setting is on.
public func lumigramJumpToFirstMessageItem(context: AccountContext, jump: @escaping () -> Void) -> [ContextMenuItem] {
    guard LumigramSettings.shared[.jumpToFirstMessage] else {
        return []
    }
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    return [.action(ContextMenuActionItem(text: strings[.jumpToFirstMessage], icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/GoToMessage"), color: theme.actionSheet.primaryTextColor)
    }, action: { _, f in
        f(.dismissWithoutContent)
        jump()
    }))]
}
