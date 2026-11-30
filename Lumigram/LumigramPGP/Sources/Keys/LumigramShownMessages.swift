import Foundation

/// The messages whose look depends on someone's key (encrypted or signed messages, key messages) that chats have
/// drawn lately, so a change to that key's state draws them again instead of leaving a stale mark or key bubble.
/// Only ids are kept, in memory, a bounded number per chat.
public final class LumigramShownMessages {
    public static let shared = LumigramShownMessages()

    /// How many ids are kept per chat: more than a chat shows at once.
    public static let perChat = 300

    private let lock = NSLock()
    /// account -> chat -> message id -> author (nil when unknown).
    private var shown: [Int64: [Int64: [Int32: Int64?]]] = [:]

    public init() {
    }

    public func note(account: Int64, chat: Int64, id: Int32, author: Int64?) {
        self.lock.lock()
        defer { self.lock.unlock() }
        var messages = self.shown[account]?[chat] ?? [:]
        messages[id] = author
        if messages.count > Self.perChat {
            for old in messages.keys.sorted().prefix(messages.count - Self.perChat) {
                messages.removeValue(forKey: old)
            }
        }
        self.shown[account, default: [:]][chat] = messages
    }

    /// The messages to draw again after `peer`'s entry changed: all of their own chat (a person's one-to-one chat,
    /// or a group's own settings), and in groups the ones they wrote.
    public func affected(account: Int64, peer: Int64) -> [Int64: [Int32]] {
        self.lock.lock()
        defer { self.lock.unlock() }
        var result: [Int64: [Int32]] = [:]
        for (chat, messages) in self.shown[account] ?? [:] {
            let ids = chat == peer ? Array(messages.keys) : messages.filter { $0.value == peer }.map(\.key)
            if !ids.isEmpty {
                result[chat] = ids.sorted()
            }
        }
        return result
    }

    public func removeAccount(_ account: Int64) {
        self.lock.lock()
        self.shown.removeValue(forKey: account)
        self.lock.unlock()
    }
}
