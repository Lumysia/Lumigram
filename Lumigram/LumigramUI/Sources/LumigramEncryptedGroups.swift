import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import LumigramCore
import LumigramPGP

/// Who is in each encrypted group, kept current while the app runs: a message goes to every member's key, so the
/// list is read when sending, and a member who joins without a key stops the group from encrypting until they share
/// one.
enum LumigramEncryptedGroups {
    private static let lock = NSLock()
    private static var members: [String: [Int64]] = [:]
    private static var watchers: [String: Disposable] = [:]

    private static func name(_ account: Int64, _ group: Int64) -> String {
        return "\(account):\(group)"
    }

    static func isGroup(_ peerId: Int64) -> Bool {
        let namespace = EnginePeer.Id(peerId).namespace
        return namespace == Namespaces.Peer.CloudGroup || namespace == Namespaces.Peer.CloudChannel
    }

    /// The other members, nil until the list is known.
    static func members(account: Int64, group: Int64) -> [Int64]? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.members[self.name(account, group)]
    }

    /// Keeps the member list of `group` current; does nothing if it already does.
    static func watch(context: AccountContext, group: EnginePeer.Id) {
        let account = context.account.peerId
        let key = self.name(account.toInt64(), group.toInt64())
        self.lock.lock()
        let watching = self.watchers[key] != nil
        self.lock.unlock()
        if watching {
            return
        }
        let ids: Signal<[EnginePeer.Id]?, NoError>
        if group.namespace == Namespaces.Peer.CloudGroup {
            ids = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: group))
            |> map { participants -> [EnginePeer.Id]? in
                return participants.knownValue?.map(\.peerId)
            }
        } else {
            // A supergroup's list comes from the server; it is fetched again whenever the member count changes.
            ids = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: group))
            |> distinctUntilChanged
            |> mapToSignal { count -> Signal<[EnginePeer.Id]?, NoError> in
                if let count, count > LumigramEncryptionRules.maxGroupMembers + 1 {
                    // Too big to encrypt: a list longer than the limit says so without fetching it.
                    return .single(Array(repeating: group, count: LumigramEncryptionRules.maxGroupMembers + 2))
                }
                return context.engine.peers.channelMembers(peerId: group, limit: Int32(LumigramEncryptionRules.maxGroupMembers + 2))
                |> map { participants -> [EnginePeer.Id]? in
                    return participants?.map(\.peer.id)
                }
            }
        }
        let disposable = (ids |> deliverOnMainQueue).start(next: { ids in
            self.lock.lock()
            self.members[key] = ids.map { $0.filter { $0 != account }.map { $0.toInt64() } }
            self.lock.unlock()
        })
        self.lock.lock()
        if self.watchers[key] == nil {
            self.watchers[key] = disposable
            self.lock.unlock()
        } else {
            self.lock.unlock()
            disposable.dispose()
        }
    }

    static func stopWatching(account: Int64, group: Int64) {
        self.lock.lock()
        let disposable = self.watchers.removeValue(forKey: self.name(account, group))
        self.members[self.name(account, group)] = nil
        self.lock.unlock()
        disposable?.dispose()
    }

    /// The group's state for sending, from its members' entries.
    static func state(account: Int64, group: Int64, own: LumigramOwnKeyCondition) -> LumigramEncryption.ChatState {
        let store = LumigramEncryptionStore.shared(account: account)
        let entries = self.members(account: account, group: group).map { $0.map { store.peer($0) } }
        return LumigramEncryptionRules.groupState(store.peer(group), members: entries, own: own)
    }

    /// The members' public keys to encrypt to, nil unless every member has one.
    static func recipients(account: Int64, group: Int64) -> [String]? {
        guard let members = self.members(account: account, group: group) else {
            return nil
        }
        let store = LumigramEncryptionStore.shared(account: account)
        let keys = members.compactMap { store.peer($0).key?.publicKey }
        return keys.count == members.count ? keys : nil
    }

    /// Members without a key, for the group's encryption screen.
    static func membersWithoutKeys(account: Int64, group: Int64) -> [Int64] {
        let store = LumigramEncryptionStore.shared(account: account)
        return (self.members(account: account, group: group) ?? []).filter { store.peer($0).key == nil }
    }
}
