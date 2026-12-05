import Foundation
import LumigramUIHooks

/// Puts LumigramUI's side of what TelegramUI and PeerInfoScreen call in place (`LumigramUIImplementation`), from
/// LumigramUIRegistration.m when a binary that links LumigramUI loads.
@_cdecl("LumigramRegisterUI")
public func lumigramRegisterUI() {
    LumigramUIImplementation.start = { lumigramStart(sharedContext: $0) }
    LumigramUIImplementation.updateAppBadge = { lumigramUpdateAppBadge($0, iconName: $1) }
    LumigramUIImplementation.quickReply = { lumigramQuickReply($0, account: $1, peerId: $2) }
    LumigramUIImplementation.allowsLinkPreviews = { lumigramAllowsLinkPreviews(context: $0, peerId: $1) }
    LumigramUIImplementation.sendsWithoutFormatting = { lumigramSendsWithoutFormatting(context: $0, peerId: $1) }
    LumigramUIImplementation.chatLockItems = { lumigramChatLockItems(controller: $0, context: $1, state: $2, relayout: $3) }
    LumigramUIImplementation.shownMessage = { lumigramShownMessage($0, context: $1) }
    LumigramUIImplementation.notificationMessages = { lumigramNotificationMessages($0, context: $1) }
    LumigramUIImplementation.shownMedia = { lumigramShownMedia($0, context: $1) }
    LumigramUIImplementation.decryptNearScreen = { lumigramDecryptNearScreen($0, associatedData: $1, context: $2) }
    LumigramUIImplementation.outgoingPieces = { lumigramOutgoingPieces($0, context: $1, peerId: $2) }
    LumigramUIImplementation.cleanedLinks = { lumigramCleanedLinks(in: $0) }
    LumigramUIImplementation.cleanedLink = { lumigramCleanedLink($0) }
    LumigramUIImplementation.messageActions = { lumigramMessageActions(context: $0, message: $1, interfaceInteraction: $2) }
    LumigramUIImplementation.jumpToFirstMessageItem = { lumigramJumpToFirstMessageItem(context: $0, jump: $1) }
    LumigramUIImplementation.forwardToSavedItem = { lumigramForwardToSavedItem(context: $0, messages: $1) }
    LumigramUIImplementation.openChatMessage = { lumigramOpenChatMessage($0, open: $1) }
    LumigramUIImplementation.shared = { lumigramShared($0, context: $1) }
    LumigramUIImplementation.userInfoRows = { lumigramUserInfoRows(context: $0, peerId: $1, userId: $2, datacenterId: $3, isMutualContact: $4, strings: $5) }
    LumigramUIImplementation.groupInfoRows = { lumigramGroupInfoRows(context: $0, peer: $1, strings: $2) }
    LumigramUIImplementation.settingsScreen = { lumigramSettingsScreen(context: $0) }
    LumigramUIImplementation.settingsIcon = { lumigramSettingsIcon }
    LumigramUIImplementation.asksBeforeCalling = { lumigramAsksBeforeCalling(context: $0, isVideo: $1, call: $2) }
}
