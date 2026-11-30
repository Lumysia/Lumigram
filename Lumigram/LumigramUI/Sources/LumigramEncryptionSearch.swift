import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import TelegramStringFormatting
import LumigramBase
import LumigramCore
import LumigramPGP

/// Search in encrypted messages, opt-in. Telegram searches on its servers, which only hold OpenPGP text, so this
/// device keeps its own index of the messages it decrypted: a file of records sealed with a key that stays in this
/// device's Keychain (`LumigramDeviceSecret`, never synced, never in backups). It is filled as messages are shown,
/// and removed when the setting goes off, when the account's key is removed, or when the account logs out.
enum LumigramEncryptionSearch {
    private static let secretName = "search-index"
    private static let queue = Queue(name: "lumigram.encryption-search")
    private static let lock = NSLock()
    private static var noted = Set<String>()
    private static var pending: [LumigramPGP.Index.Record] = []
    private static var flushScheduled = false

    private static var path: String? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = support.appendingPathComponent("lumigram", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return directory.appendingPathComponent("encrypted-search.index").path
    }

    static var isOn: Bool {
        return LumigramSettings.shared[.encryptedSearch]
    }

    /// Notes a shown message: an encrypted one this device decrypted goes into the index (once).
    static func note(_ message: Message, context: AccountContext) {
        guard self.isOn, LumigramEncryption.isMessage(message.text) else {
            return
        }
        let account = context.account.peerId.toInt64()
        let chat = message.id.peerId.toInt64()
        let name = "\(account):\(chat):\(message.id.id):\(message.text.hashValue)"
        self.lock.lock()
        let seen = !self.noted.insert(name).inserted
        self.lock.unlock()
        if seen {
            return
        }
        let shown = LumigramEncryption.Message(text: message.text, account: account, chat: chat, author: message.author?.id.toInt64(), incoming: message.flags.contains(.Incoming), trustedSender: message.forwardInfo == nil, stableId: message.stableId, id: message.id.id)
        self.queue.async {
            guard case let .decrypted(text, _) = LumigramEncryptionEngine.outcome(shown) else {
                return
            }
            self.lock.lock()
            self.pending.append(LumigramPGP.Index.Record(account: account, chat: chat, id: message.id.id, timestamp: message.timestamp, text: text))
            let schedule = !self.flushScheduled
            self.flushScheduled = true
            self.lock.unlock()
            if schedule {
                self.queue.after(2.0) {
                    self.flush()
                }
            }
        }
    }

    private static func flush() {
        self.lock.lock()
        let records = self.pending
        self.pending = []
        self.flushScheduled = false
        self.lock.unlock()
        guard !records.isEmpty, let path = self.path, let key = LumigramDeviceSecret.hex(self.secretName, create: true) else {
            return
        }
        try? LumigramPGP.Index.add(path: path, key: key, records: records)
    }

    /// Messages of the account (in `chat`, if given) holding every word of `query`, newest first.
    static func search(_ query: String, account: Int64, chat: Int64?, completion: @escaping ([LumigramPGP.Index.Hit]) -> Void) {
        self.queue.async {
            self.flush()
            var hits: [LumigramPGP.Index.Hit] = []
            if let path = self.path, let key = LumigramDeviceSecret.hex(self.secretName, create: false) {
                hits = (try? LumigramPGP.Index.search(path: path, key: key, query: query, account: account, chat: chat, limit: 200)) ?? []
            }
            Queue.mainQueue().async {
                completion(hits)
            }
        }
    }

    /// Forgets one chat's entries (its encryption was turned off or its keys forgotten).
    static func removeChat(account: Int64, chat: Int64) {
        self.queue.async {
            if let path = self.path, let key = LumigramDeviceSecret.hex(self.secretName, create: false) {
                try? LumigramPGP.Index.remove(path: path, key: key, account: account, chats: [chat])
            }
            self.forgetNoted(prefix: "\(account):\(chat):")
        }
    }

    /// Forgets an account's entries (it logged out, or its key was removed).
    static func removeAccount(_ account: Int64) {
        self.queue.async {
            if let path = self.path, let key = LumigramDeviceSecret.hex(self.secretName, create: false) {
                try? LumigramPGP.Index.remove(path: path, key: key, account: account)
            }
            self.forgetNoted(prefix: "\(account):")
        }
    }

    /// Deletes the index and its key: the setting went off.
    static func removeAll() {
        self.queue.async {
            self.lock.lock()
            self.pending = []
            self.noted = []
            self.lock.unlock()
            if let path = self.path {
                try? FileManager.default.removeItem(atPath: path)
                try? FileManager.default.removeItem(atPath: path + ".partial")
            }
            LumigramDeviceSecret.remove(self.secretName)
        }
    }

    private static func forgetNoted(prefix: String) {
        self.lock.lock()
        self.noted = self.noted.filter { !$0.hasPrefix(prefix) }
        self.lock.unlock()
    }
}

/// The search screen: a field, and the messages it finds; a tap opens the message in its chat.
func lumigramEncryptionSearchScreen(context: AccountContext, chat: EnginePeer.Id?) -> ViewController {
    let account = context.account.peerId.toInt64()
    var query = ""
    var hits: [LumigramPGP.Index.Hit] = []
    var names: [Int64: String] = [:]
    var searched = ""
    let (controller, handle) = lumigramListScreen(context: context, title: { $0.searchEncrypted }) { strings, handle in
        var sections = [LumigramListSection(header: nil, rows: [
            .input(strings.searchPlaceholder, query, { text in
                query = text
                let current = text
                LumigramEncryptionSearch.search(text, account: account, chat: chat?.toInt64()) { found in
                    guard current == query else {
                        return
                    }
                    hits = found
                    searched = current
                    let missing = Set(found.map(\.chat)).subtracting(names.keys)
                    if !missing.isEmpty {
                        let _ = (context.engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id($0)) }))
                        |> deliverOnMainQueue).start(next: { peers in
                            for (id, peer) in peers {
                                if let peer {
                                    names[id.toInt64()] = peer.compactDisplayTitle
                                }
                            }
                            handle.reload()
                        })
                    }
                    handle.reload()
                }
            }),
        ], footer: LumigramEncryptionSearch.isOn ? nil : strings.searchIsOff)]
        if !hits.isEmpty {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            sections.append(LumigramListSection(header: nil, rows: hits.map { hit -> LumigramListSection.Row in
                let date = stringForRelativeTimestamp(strings: presentationData.strings, relativeTimestamp: hit.timestamp, relativeTo: Int32(Date().timeIntervalSince1970), dateTimeFormat: presentationData.dateTimeFormat)
                let title = chat == nil ? (names[hit.chat] ?? "") + " · " + date : date
                return .disclosure(hit.snippet, label: title, {
                    let peerId = EnginePeer.Id(hit.chat)
                    context.sharedContext.navigateToChat(accountId: context.account.id, peerId: peerId, messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: hit.id))
                })
            }, footer: nil))
        } else if !searched.isEmpty && searched == query {
            sections.append(LumigramListSection(header: nil, rows: [], footer: strings.searchNoResults))
        }
        return sections
    }
    let _ = handle
    return controller
}
