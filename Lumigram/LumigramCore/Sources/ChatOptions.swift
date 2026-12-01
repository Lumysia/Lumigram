import Foundation
import LumigramBase

/// A switch kept per chat. Each is one setting listing the chats it is on for, as `account:chat`, so the
/// notification service reads it from the app group and it travels to other devices like any other setting.
public enum LumigramChatOption {
    /// Messages are drawn under Telegram's spoiler dust until tapped.
    case invisibleInk
    /// Notifications and the chat list say only "New message".
    case hidePreviews

    var key: LumigramSettings.Key<[String]> {
        switch self {
        case .invisibleInk:
            return .invisibleInkChats
        case .hidePreviews:
            return .hiddenPreviewChats
        }
    }

    static func entry(account: Int64, chat: Int64) -> String {
        return "\(account):\(chat)"
    }
}

public extension LumigramSettings {
    func isOn(_ option: LumigramChatOption, account: Int64, chat: Int64) -> Bool {
        return self[option.key].contains(LumigramChatOption.entry(account: account, chat: chat))
    }

    func set(_ option: LumigramChatOption, account: Int64, chat: Int64, on: Bool) {
        let entry = LumigramChatOption.entry(account: account, chat: chat)
        var chats = self[option.key].filter { $0 != entry }
        if on {
            chats.append(entry)
        }
        self[option.key] = chats
    }
}

/// Whether a chat's messages are drawn under spoiler dust (Invisible Ink).
public func lumigramInvisibleInk(account: Int64, chat: Int64) -> Bool {
    return LumigramSettings.shared.isOn(.invisibleInk, account: account, chat: chat)
}

/// Whether a chat's notifications and chat list row hide what was said.
public func lumigramHidesPreview(account: Int64, chat: Int64) -> Bool {
    return LumigramSettings.shared.isOn(.hidePreviews, account: account, chat: chat)
}

/// What a notification or the chat list says in place of a hidden message.
public func lumigramNewMessageText(languageCode: String = Locale.preferredLanguages.first ?? "en") -> String {
    return languageCode.hasPrefix("zh") ? "新消息" : "New message"
}
