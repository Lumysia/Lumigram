import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import LumigramCore
import LumigramPGP

/// Who is in each encrypted group, kept current while the app runs and read again right before sending: a message
/// goes to every member who gets the group's messages (a key, trusted in strict mode); the others are left out and
/// told about when sending.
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
                return context.engine.peers.channelMembers(peerId: group, limit: Int32(LumigramEncryptionRules.maxGroupMembers + 1))
                |> map { participants -> [EnginePeer.Id]? in
                    return participants?.map(\.peer.id)
                }
            }
        }
        let disposable = (ids |> deliverOnMainQueue).start(next: { ids in
            self.lock.lock()
            self.members[key] = ids.map { $0.filter { $0 != account }.map { $0.toInt64() } }
            self.lock.unlock()
            // Whether anyone here can read it decides between Encrypted and Waiting.
            LumigramEncryption.lockChanged(account: account.toInt64())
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

    /// Reads the member list again right before an encrypted send: someone may have left and someone else joined
    /// without the member count changing. Basic groups' lists are kept current by Telegram already.
    static func refresh(context: AccountContext, group: EnginePeer.Id) -> Signal<Void, NoError> {
        let account = context.account.peerId
        guard group.namespace == Namespaces.Peer.CloudChannel else {
            return .single(Void())
        }
        let key = self.name(account.toInt64(), group.toInt64())
        let limit = LumigramEncryptionRules.maxGroupMembers + 1
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: group))
        |> mapToSignal { count -> Signal<Void, NoError> in
            // One page of members is all we read: without a count, or past it, the list can't be complete.
            guard let count, count <= limit else {
                self.lock.lock()
                self.members[key] = Array(repeating: group.toInt64(), count: limit + 1)
                self.lock.unlock()
                return .single(Void())
            }
            return context.engine.peers.channelMembers(peerId: group, limit: Int32(limit))
            |> take(1)
            |> map { participants -> Void in
                self.lock.lock()
                self.members[key] = participants.map { $0.map(\.peer.id).filter { $0 != account }.map { $0.toInt64() } }
                self.lock.unlock()
                return Void()
            }
        }
    }

    /// Whether we post to the group as someone else: as the group itself (an anonymous admin) or as a channel. No
    /// key belongs to those, so nothing encrypted can be sent that way.
    static func postsAsSomeoneElse(context: AccountContext, group: EnginePeer.Id) -> Signal<Bool, NoError> {
        let account = context.account.peerId
        return context.account.postbox.transaction { transaction -> Bool in
            let sendAs = (transaction.getPeerCachedData(peerId: group) as? CachedChannelData)?.sendAsPeerId
            if let sendAs {
                return sendAs != account
            }
            if let channel = transaction.getPeer(group) as? TelegramChannel, let rights = channel.adminRights {
                return rights.rights.contains(.canBeAnonymous)
            }
            return false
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

    /// The public keys of the members who get the group's messages; nil while the member list isn't known or nobody
    /// does.
    static func recipients(account: Int64, group: Int64) -> [String]? {
        guard let members = self.members(account: account, group: group) else {
            return nil
        }
        let store = LumigramEncryptionStore.shared(account: account)
        let groupEntry = store.peer(group)
        let keys = members.compactMap { member -> String? in
            let entry = store.peer(member)
            return LumigramEncryptionRules.receivesGroupMessages(entry, group: groupEntry) ? entry.key?.publicKey : nil
        }
        return keys.isEmpty ? nil : keys
    }

    /// Whether a member has a key the group's messages would be encrypted to (false while the list isn't known).
    static func anyMemberKey(account: Int64, group: Int64) -> Bool {
        return (self.recipients(account: account, group: group) ?? []).isEmpty == false
    }

    /// Members who can't read the group's messages: no key, or (strict mode) one not trusted yet.
    static func membersLeftOut(account: Int64, group: Int64) -> [Int64] {
        let store = LumigramEncryptionStore.shared(account: account)
        let groupEntry = store.peer(group)
        return (self.members(account: account, group: group) ?? []).filter { !LumigramEncryptionRules.receivesGroupMessages(store.peer($0), group: groupEntry) }
    }

    private static var lastSeen: [String: (reading: Set<Int64>, leftOut: Set<Int64>)] = [:]

    /// Who started reading, or can't, since the last send to the group (nothing on the first send of a launch):
    /// told when sending, the moment it matters.
    static func changesSinceLastSend(account: Int64, group: Int64) -> (sharedKey: [Int64], cantRead: [Int64]) {
        let members = Set(self.members(account: account, group: group) ?? [])
        let leftOut = Set(self.membersLeftOut(account: account, group: group))
        let reading = members.subtracting(leftOut)
        let key = self.name(account, group)
        self.lock.lock()
        let previous = self.lastSeen[key]
        self.lastSeen[key] = (reading, leftOut)
        self.lock.unlock()
        guard let previous else {
            return ([], [])
        }
        return (Array(reading.subtracting(previous.reading)).sorted(), Array(leftOut.subtracting(previous.leftOut)).sorted())
    }
}
