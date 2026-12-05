import Foundation
import LumigramHooks

/// Puts LumigramCore's side of what Telegram's modules call in place (`LumigramImplementation`), from
/// LumigramCoreRegistration.m when a binary that links LumigramCore loads.
@_cdecl("LumigramRegisterCore")
public func lumigramRegisterCore() {
    LumigramImplementation.chatListPreview = { lumigramChatListPreview($0, languageCode: $1, account: $2, chat: $3, unread: $4, isMessageRow: $5) }
    LumigramImplementation.shareConfirmation = { lumigramShareConfirmation(peerIds: $0, account: $1, languageCode: $2) }
    LumigramImplementation.summarizeAction = { lumigramSummarizeAction(account: $0, chat: $1, unread: $2, languageCode: $3) }
}
