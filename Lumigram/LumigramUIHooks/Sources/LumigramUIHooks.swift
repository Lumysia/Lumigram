import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import ChatPresentationInterfaceState
import LumigramBase
import LumigramHooks

/// LumigramUI's side of the functions below, put in place when the app or an extension loads (`lumigramRegisterUI`).
/// Until then each traps in a debug build and in a release build does what keeps an encrypted chat safe, else what
/// Telegram does.
public enum LumigramUIImplementation {
    public static var start: (SharedAccountContext) -> Void = { _ in unregistered(()) }
    public static var updateAppBadge: (UIImageView, String?) -> Void = { _, _ in unregistered(()) }
    /// Messages leave as they are; TelegramCore refuses plain text in a chat that encrypts.
    public static var quickReply: ([EnqueueMessage], Account, EnginePeer.Id) -> Signal<[EnqueueMessage], NoError> = { messages, _, _ in unregistered(Signal<[EnqueueMessage], NoError>.single(messages)) }
    public static var allowsLinkPreviews: (AccountContext, EnginePeer.Id?) -> Bool = { context, peerId in unregistered(!encrypts(context, peerId)) }
    public static var sendsWithoutFormatting: (AccountContext, EnginePeer.Id?) -> Bool = { context, peerId in unregistered(encrypts(context, peerId)) }
    public static var chatLockItems: (ViewController, AccountContext, ChatPresentationInterfaceState, @escaping () -> Void) -> [UIBarButtonItem] = { _, _, _, _ in unregistered([]) }
    public static var shownMessage: (EngineRawMessage, AccountContext) -> EngineRawMessage = { message, _ in unregistered(message) }
    public static var notificationMessages: ([EngineRawMessage], AccountContext) -> [EngineRawMessage] = { messages, _ in unregistered(messages) }
    public static var shownMedia: (EngineRawMessage, AccountContext) -> [EngineRawMedia] = { message, _ in unregistered(message.media) }
    public static var decryptNearScreen: ([EngineRawMessage], ChatMessageItemAssociatedData, AccountContext) -> Void = { _, _, _ in unregistered(()) }
    public static var outgoingPieces: ([(text: NSAttributedString, entities: [MessageTextEntity])], AccountContext, EnginePeer.Id?) -> [(text: NSAttributedString, entities: [MessageTextEntity])] = { pieces, _, _ in unregistered(pieces) }
    public static var cleanedLinks: (NSAttributedString) -> NSAttributedString = { text in unregistered(text) }
    public static var cleanedLink: (String) -> String = { link in unregistered(link) }
    public static var messageActions: (AccountContext, EngineRawMessage, ChatPanelInterfaceInteraction?) -> [ContextMenuItem] = { _, _, _ in unregistered([]) }
    public static var jumpToFirstMessageItem: (AccountContext, @escaping () -> Void) -> [ContextMenuItem] = { _, _ in unregistered([]) }
    public static var forwardToSavedItem: (AccountContext, [EngineRawMessage]) -> [ContextMenuItem] = { _, _ in unregistered([]) }
    public static var openChatMessage: (OpenChatMessageParams, @escaping (OpenChatMessageParams) -> Bool) -> Bool = { params, open in unregistered(open(params)) }
    public static var shared: (ShareControllerSubject, AccountContext) -> ShareControllerSubject = { subject, _ in unregistered(subject) }
    public static var userInfoRows: (AccountContext, EnginePeer.Id, Int64, Int?, Bool, PresentationStrings) -> [LumigramInfoRow] = { _, _, _, _, _, _ in unregistered([]) }
    public static var groupInfoRows: (AccountContext, EnginePeer?, PresentationStrings) -> [LumigramInfoRow] = { _, _, _ in unregistered([]) }
    public static var settingsScreen: (AccountContext) -> ViewController = { _ in unregistered(ViewController(navigationBarPresentationData: nil)) }
    public static var settingsIcon: () -> UIImage? = { unregistered(nil) }
    public static var asksBeforeCalling: (AccountContext, Bool, @escaping () -> Void) -> Bool = { _, _, _ in unregistered(false) }
}

private func unregistered<Result>(_ result: Result) -> Result {
    assertionFailure("LumigramUI isn't registered in this process")
    return result
}

private func encrypts(_ context: AccountContext, _ peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return false
    }
    return LumigramEncryptedChats.peers(account: context.account.peerId.toInt64()).contains(peerId.toInt64())
}

/// A row Lumigram adds to a profile, with its own tap and long press.
public struct LumigramInfoRow {
    public let label: String
    public let text: String
    public let action: (AccountContext) -> ((ASDisplayNode, Promise<Bool>?) -> Void)?
    public let contextAction: (AccountContext) -> ((ASDisplayNode, ContextGesture?, CGPoint?) -> Void)?

    public init(label: String, text: String, action: @escaping (AccountContext) -> ((ASDisplayNode, Promise<Bool>?) -> Void)?, contextAction: @escaping (AccountContext) -> ((ASDisplayNode, ContextGesture?, CGPoint?) -> Void)?) {
        self.label = label
        self.text = text
        self.action = action
        self.contextAction = contextAction
    }
}

/// The name of Lumigram's settings entry, the same in every language.
public let lumigramSettingsTitle = "Lumigram"

public var lumigramSettingsIcon: UIImage? {
    return LumigramUIImplementation.settingsIcon()
}

public func lumigramStart(sharedContext: SharedAccountContext) {
    LumigramUIImplementation.start(sharedContext)
}

public func lumigramUpdateAppBadge(_ badgeView: UIImageView, iconName: String?) {
    LumigramUIImplementation.updateAppBadge(badgeView, iconName)
}

public func lumigramQuickReply(_ messages: [EnqueueMessage], account: Account, peerId: EnginePeer.Id) -> Signal<[EnqueueMessage], NoError> {
    return LumigramUIImplementation.quickReply(messages, account, peerId)
}

public func lumigramAllowsLinkPreviews(context: AccountContext, peerId: EnginePeer.Id?) -> Bool {
    return LumigramUIImplementation.allowsLinkPreviews(context, peerId)
}

public func lumigramSendsWithoutFormatting(context: AccountContext, peerId: EnginePeer.Id?) -> Bool {
    return LumigramUIImplementation.sendsWithoutFormatting(context, peerId)
}

public func lumigramChatLockItems(controller: ViewController, context: AccountContext, state: ChatPresentationInterfaceState, relayout: @escaping () -> Void) -> [UIBarButtonItem] {
    return LumigramUIImplementation.chatLockItems(controller, context, state, relayout)
}

public func lumigramShownMessage(_ message: EngineRawMessage, context: AccountContext) -> EngineRawMessage {
    return LumigramUIImplementation.shownMessage(message, context)
}

public func lumigramNotificationMessages(_ messages: [EngineRawMessage], context: AccountContext) -> [EngineRawMessage] {
    return LumigramUIImplementation.notificationMessages(messages, context)
}

public func lumigramShownMedia(_ message: EngineRawMessage, context: AccountContext) -> [EngineRawMedia] {
    return LumigramUIImplementation.shownMedia(message, context)
}

public func lumigramDecryptNearScreen(_ messages: [EngineRawMessage], associatedData: ChatMessageItemAssociatedData, context: AccountContext) {
    LumigramUIImplementation.decryptNearScreen(messages, associatedData, context)
}

public func lumigramOutgoingPieces(_ pieces: [(text: NSAttributedString, entities: [MessageTextEntity])], context: AccountContext, peerId: EnginePeer.Id?) -> [(text: NSAttributedString, entities: [MessageTextEntity])] {
    return LumigramUIImplementation.outgoingPieces(pieces, context, peerId)
}

public func lumigramCleanedLinks(in text: NSAttributedString) -> NSAttributedString {
    return LumigramUIImplementation.cleanedLinks(text)
}

public func lumigramCleanedLink(_ link: String) -> String {
    return LumigramUIImplementation.cleanedLink(link)
}

public func lumigramMessageActions(context: AccountContext, message: EngineRawMessage, interfaceInteraction: ChatPanelInterfaceInteraction?) -> [ContextMenuItem] {
    return LumigramUIImplementation.messageActions(context, message, interfaceInteraction)
}

public func lumigramJumpToFirstMessageItem(context: AccountContext, jump: @escaping () -> Void) -> [ContextMenuItem] {
    return LumigramUIImplementation.jumpToFirstMessageItem(context, jump)
}

public func lumigramForwardToSavedItem(context: AccountContext, messages: [EngineRawMessage]) -> [ContextMenuItem] {
    return LumigramUIImplementation.forwardToSavedItem(context, messages)
}

public func lumigramOpenChatMessage(_ params: OpenChatMessageParams, open: @escaping (OpenChatMessageParams) -> Bool) -> Bool {
    return LumigramUIImplementation.openChatMessage(params, open)
}

public func lumigramShared(_ subject: ShareControllerSubject, context: AccountContext) -> ShareControllerSubject {
    return LumigramUIImplementation.shared(subject, context)
}

public func lumigramUserInfoRows(context: AccountContext, peerId: EnginePeer.Id, userId: Int64, datacenterId: Int?, isMutualContact: Bool, strings: PresentationStrings) -> [LumigramInfoRow] {
    return LumigramUIImplementation.userInfoRows(context, peerId, userId, datacenterId, isMutualContact, strings)
}

public func lumigramGroupInfoRows(context: AccountContext, peer: EnginePeer?, strings: PresentationStrings) -> [LumigramInfoRow] {
    return LumigramUIImplementation.groupInfoRows(context, peer, strings)
}

public func lumigramSettingsScreen(context: AccountContext) -> ViewController {
    return LumigramUIImplementation.settingsScreen(context)
}

public func lumigramAsksBeforeCalling(context: AccountContext, isVideo: Bool, call: @escaping () -> Void) -> Bool {
    return LumigramUIImplementation.asksBeforeCalling(context, isVideo, call)
}

/// Whether forwarding hides the senders' names by default: the setting, where Telegram allows it (only Premium
/// forwards formatted text without names).
public func lumigramForwardsWithoutNames(context: AccountContext, messages: [EngineRawMessage]) -> Bool {
    return LumigramSettings.shared[.forwardWithoutNames] && (context.isPremium || !messages.contains { $0.richText != nil })
}

/// Whether Edit is offered: not for a message shown decrypted (the editor would hold its text, and saving would put
/// it on the server), and not at all in a chat that encrypts, where TelegramCore refuses every edit.
public func lumigramAllowsEditing(_ text: String, account: Int64, chat: Int64, id: Int32) -> Bool {
    return !LumigramEncryptedChats.peers(account: account).contains(chat) && !lumigramIsDecrypted(text, account: account, chat: chat, id: id)
}

/// Whether a message is shown decrypted (see `lumigramIsDecrypted`), for Telegram modules that see LumigramUIHooks only.
public func lumigramIsShownDecrypted(_ text: String, account: Int64, chat: Int64, id: Int32) -> Bool {
    return lumigramIsDecrypted(text, account: account, chat: chat, id: id)
}
