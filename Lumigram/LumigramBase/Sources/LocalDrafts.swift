import Foundation

/// Chats whose drafts stay on this device. Telegram uploads the draft being typed; in an encrypted chat that
/// would be the plaintext. TelegramCore reads this without knowing the account, so a chat counts when any account
/// encrypts with that peer.
public enum LumigramLocalDrafts {
    private static let key = LumigramDefaults.key("localDraftPeers")

    public static func contains(_ peerId: Int64) -> Bool {
        guard let accounts = LumigramDefaults.store.dictionary(forKey: self.key) else {
            return false
        }
        let peer = NSNumber(value: peerId)
        return accounts.values.contains { ($0 as? [NSNumber])?.contains(peer) ?? false }
    }

    public static func set(_ peerIds: Set<Int64>, account: Int64) {
        var accounts = LumigramDefaults.store.dictionary(forKey: self.key) ?? [:]
        accounts["\(account)"] = peerIds.isEmpty ? nil : peerIds.sorted().map { NSNumber(value: $0) }
        LumigramDefaults.store.set(accounts, forKey: self.key)
    }
}
