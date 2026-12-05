import Foundation

/// LumigramCore's side of the functions in this module that need its texts or features, put in place when a binary
/// that links LumigramCore loads (`lumigramRegisterCore`). Until then each traps in a debug build and in a release
/// build gives what keeps a chat private, else what Telegram does.
public enum LumigramImplementation {
    /// A chat with hidden previews shows none; other text shows as it is.
    public static var chatListPreview: (_ text: String, _ languageCode: String, _ account: Int64, _ chat: Int64, _ unread: Bool, _ isMessageRow: Bool) -> String = { text, _, account, chat, _, isMessageRow in
        unregistered(!isMessageRow && lumigramHidesPreview(account: account, chat: chat) ? "" : text)
    }
    /// No question; TelegramCore then refuses plain text for a chat that encrypts.
    public static var shareConfirmation: (_ peerIds: [Int64], _ account: Int64, _ languageCode: String) -> LumigramShareConfirmation? = { _, _, _ in unregistered(nil) }
    public static var summarizeAction: (_ account: Int64, _ chat: Int64, _ unread: Int32, _ languageCode: String) -> LumigramMenuAction? = { _, _, _, _ in unregistered(nil) }
}

private func unregistered<Result>(_ result: Result) -> Result {
    assertionFailure("LumigramCore isn't registered in this process")
    return result
}
