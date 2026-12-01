import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import LumigramCore
import LumigramPGP

extension LumigramStrings {
    var invisibleInk: String { self.text("Invisible Ink", zh: "隐形墨水") }
    var invisibleInkFooter: String { self.text("Messages stay blurred until you tap them.", zh: "消息保持模糊，点一下才显示。") }
    var hidePreviews: String { self.text("Hide Previews", zh: "隐藏预览") }
    var hidePreviewsFooter: String { self.text("Notifications and the chat list say only “New message”.", zh: "通知和聊天列表只显示“新消息”。") }
}

/// Invisible Ink: a chat's messages drawn under Telegram's spoiler dust until tapped. The text bubble and the reply
/// header cover all text with a spoiler as they lay it out (`lumigramInvisibleInk`); photos and videos are marked as
/// spoilers here, on the message the chat shows, never on the stored one. Nothing changes on the wire.
enum LumigramInvisibleInk {
    /// The messages chats drew lately, so the switch takes effect on them at once.
    private static let shown = LumigramShownMessages()

    static func shownMessage(_ message: EngineRawMessage, context: AccountContext) -> EngineRawMessage {
        let account = context.account.peerId.toInt64()
        let chat = message.id.peerId.toInt64()
        self.shown.note(account: account, chat: chat, id: message.id.id, author: nil)
        guard lumigramInvisibleInk(account: account, chat: chat), !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) else {
            return message
        }
        let hasPicture = message.media.contains { media in
            if media is TelegramMediaImage {
                return true
            }
            if let file = media as? TelegramMediaFile {
                return file.isVideo && !file.isInstantVideo
            }
            return false
        }
        return hasPicture ? message.withUpdatedAttributes(message.attributes + [MediaSpoilerMessageAttribute()]) : message
    }

    fileprivate static func redraw(context: AccountContext, chat: EnginePeer.Id) {
        let ids = self.shown.affected(account: context.account.peerId.toInt64(), peer: chat.toInt64())[chat.toInt64()] ?? []
        LumigramEncryptedMedia.redisplay(context: context, ids: ids.map { EngineMessage.Id(peerId: chat, namespace: Namespaces.Message.Cloud, id: $0) })
    }
}

/// The per-chat switches of a chat's Privacy screen.
func lumigramChatOptionsSections(context: AccountContext, peerId: EnginePeer.Id, strings: LumigramStrings, handle: LumigramListScreenHandle) -> [LumigramListSection] {
    let account = context.account.peerId.toInt64()
    let chat = peerId.toInt64()
    let settings = LumigramSettings.shared
    return [
        LumigramListSection(header: nil, rows: [
            .toggle(strings.invisibleInk, settings.isOn(.invisibleInk, account: account, chat: chat), { on in
                settings.set(.invisibleInk, account: account, chat: chat, on: on)
                LumigramInvisibleInk.redraw(context: context, chat: peerId)
                handle.reload()
            }),
        ], footer: strings.invisibleInkFooter),
        LumigramListSection(header: nil, rows: [
            .toggle(strings.hidePreviews, settings.isOn(.hidePreviews, account: account, chat: chat), { on in
                settings.set(.hidePreviews, account: account, chat: chat, on: on)
                // The chat list row is drawn again when its last message is.
                let _ = (context.account.postbox.transaction { transaction in
                    return transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud)
                }
                |> deliverOnMainQueue).start(next: { id in
                    if let id {
                        LumigramEncryptedMedia.redisplay(context: context, ids: [id])
                    }
                })
                handle.reload()
            }),
        ], footer: strings.hidePreviewsFooter),
    ]
}

/// The per-chat switches that are on, for the profile's Privacy row.
func lumigramChatOptionNames(account: Int64, chat: Int64, strings: LumigramStrings) -> [String] {
    var names: [String] = []
    if LumigramSettings.shared.isOn(.invisibleInk, account: account, chat: chat) {
        names.append(strings.invisibleInk)
    }
    if LumigramSettings.shared.isOn(.hidePreviews, account: account, chat: chat) {
        names.append(strings.hidePreviews)
    }
    return names
}
