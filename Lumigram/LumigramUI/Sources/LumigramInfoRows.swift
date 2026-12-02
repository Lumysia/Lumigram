import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramCore
import AccountContext
import ContextUI
import UndoUI
import AppBundle
import LumigramCore
import LumigramText

public struct LumigramInfoRow {
    public let label: String
    public let text: String
    public let copyable: Bool
    let onTap: (() -> Void)?

    public init(label: String, text: String, copyable: Bool = true) {
        self.init(label: label, text: text, copyable: copyable, action: nil)
    }

    init(label: String, text: String, copyable: Bool, action: (() -> Void)?) {
        self.label = label
        self.text = text
        self.copyable = copyable
        self.onTap = action
    }

    /// A tap: the row's own action, else copying its text, with Telegram's "copied" note.
    public func action(_ context: AccountContext) -> ((ASDisplayNode, Promise<Bool>?) -> Void)? {
        if let onTap = self.onTap {
            return { _, _ in onTap() }
        }
        guard self.copyable else {
            return nil
        }
        let text = self.text
        return { _, _ in lumigramCopy(context, text) }
    }

    /// A long press on a row with text to copy: a menu with Copy, as Telegram's own profile rows have.
    public func contextAction(_ context: AccountContext) -> ((ASDisplayNode, ContextGesture?, CGPoint?) -> Void)? {
        guard self.copyable, self.onTap == nil else {
            return nil
        }
        let text = self.text
        return { node, gesture, _ in
            guard let sourceNode = node as? ContextExtractedContentContainingNode else {
                gesture?.cancel()
                return
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let items: [ContextMenuItem] = [
                .action(ContextMenuActionItem(text: presentationData.strings.Conversation_ContextMenuCopy, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                }, action: { c, _ in
                    c?.dismiss(completion: {
                        lumigramCopy(context, text)
                    })
                })),
            ]
            let controller = makeContextController(presentationData: presentationData, source: .extracted(LumigramRowContentSource(sourceNode: sourceNode)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            context.sharedContext.mainWindow?.present(controller, on: .root)
        }
    }
}

/// Copies text and says so, like Telegram's own Copy actions.
private func lumigramCopy(_ context: AccountContext, _ text: String) {
    UIPasteboard.general.string = text
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    context.sharedContext.presentGlobalController(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_TextCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), nil)
}

/// The row lifted out of the list while its menu shows, as the profile's own rows are.
private final class LumigramRowContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .right

    private let sourceNode: ContextExtractedContentContainingNode

    init(sourceNode: ContextExtractedContentContainingNode) {
        self.sourceNode = sourceNode
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// Extra rows for a user's profile: the user id, the data center that holds
/// their profile photo, the estimated registration month, mutual-contact status,
/// and the chat's privacy (encryption, Invisible Ink, Hide Previews).
public func lumigramUserInfoRows(context: AccountContext, peerId: EnginePeer.Id, userId: Int64, datacenterId: Int?, isMutualContact: Bool, strings: PresentationStrings) -> [LumigramInfoRow] {
    let lumigramStrings = LumigramStrings(strings)
    let privacy = lumigramPrivacyInfoRow(context: context, peerId: peerId, strings: lumigramStrings).map { [$0] } ?? []
    guard LumigramSettings.shared[.showUserInfo] else {
        return privacy
    }
    var rows = [LumigramInfoRow(label: lumigramStrings[.userId], text: "\(userId)")]
    if let datacenterId {
        rows.append(LumigramInfoRow(label: lumigramStrings[.dataCenter], text: "DC \(datacenterId)"))
    }
    if let date = lumigramEstimatedRegistrationDate(userId: userId) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: strings.baseLanguageCode)
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        rows.append(LumigramInfoRow(label: lumigramStrings[.registered], text: "≈ " + formatter.string(from: date)))
    }
    if isMutualContact {
        rows.append(LumigramInfoRow(label: "", text: lumigramStrings[.mutualContact], copyable: false))
    }
    return rows + privacy
}

/// A group's profile rows: its privacy; a tap opens the group's Privacy screen. Channels get none.
public func lumigramGroupInfoRows(context: AccountContext, peer: EnginePeer?, strings: PresentationStrings) -> [LumigramInfoRow] {
    switch peer {
    case let .channel(channel)?:
        guard case .group = channel.info else {
            return []
        }
    case .legacyGroup?:
        break
    default:
        return []
    }
    guard let peerId = peer?.id else {
        return []
    }
    return lumigramPrivacyInfoRow(context: context, peerId: peerId, strings: LumigramStrings(strings)).map { [$0] } ?? []
}
