import Foundation

/// An item Telegram's modules add to one of their menus, made in LumigramCore or LumigramUI.
public struct LumigramMenuAction {
    public let title: String
    /// An SF Symbol.
    public let symbol: String
    public let run: () -> Void

    public init(title: String, symbol: String, run: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.run = run
    }
}

/// Summarize Unread in a chat's long-press menu in the chat list, when it has many unread messages and the model
/// can run.
public func lumigramSummarizeAction(account: Int64, chat: Int64, unread: Int32, languageCode: String) -> LumigramMenuAction? {
    return LumigramImplementation.summarizeAction(account, chat, unread, languageCode)
}
