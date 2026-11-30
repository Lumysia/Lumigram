import Foundation
import UIKit
import Security
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import LumigramCore
import LumigramPGP

/// Comparing emoji to verify a contact's key from afar (see `rust/src/sas.rs`). The exchange runs over ordinary
/// messages in the chat (encrypted in an encrypted chat), each a marker line and one line of JSON; Lumigram shows
/// them as short quiet notes. Nothing is marked verified without the user tapping They Match, and the other side's
/// MAC has to check out too.
enum LumigramSAS {
    static let marker = LumigramEncryption.verificationMarker

    /// One protocol message. `t` is the transaction; `start` is kept exactly as sent, since the commitment covers it.
    struct Message {
        enum Kind: String {
            case start, accept, key, mac, cancel
        }

        let kind: Kind
        let transaction: String
        let json: [String: String]
        let line: String

        static func parse(_ text: String) -> Message? {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.count == 2, lines[0] == LumigramSAS.marker, lines[1].utf8.count < 1024,
                  let object = try? JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any],
                  let kindName = object["type"] as? String, let kind = Kind(rawValue: kindName),
                  let transaction = object["t"] as? String, transaction.count == 32, transaction.allSatisfy(\.isHexDigit) else {
                return nil
            }
            var json: [String: String] = [:]
            for (key, value) in object {
                if let value = value as? String {
                    json[key] = value
                }
            }
            return Message(kind: kind, transaction: transaction, json: json, line: lines[1])
        }

        static func text(_ kind: Kind, transaction: String, _ fields: [String: String] = [:]) -> String {
            var object = fields
            object["type"] = kind.rawValue
            object["t"] = transaction
            object["v"] = "1"
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
            return LumigramSAS.marker + "\n" + (String(data: data, encoding: .utf8) ?? "{}")
        }
    }

    enum Status: Equatable {
        case waiting
        case compare([Int])
        case confirmed([Int])
        case verified
        case cancelled
        case mismatch
    }

    final class Session {
        let account: Int64
        let chat: Int64
        let transaction: String
        let initiator: Bool
        let ownFingerprint: String
        let theirFingerprint: String
        var start: String
        var secret: String
        var publicKey: String
        var commitment: String?
        var theirKey: String?
        var emoji: [Int]?
        var userConfirmed = false
        var theirMacOK = false
        var status: Status = .waiting {
            didSet {
                self.changed?(self.status)
            }
        }
        var changed: ((Status) -> Void)?

        init(account: Int64, chat: Int64, transaction: String, initiator: Bool, ownFingerprint: String, theirFingerprint: String, start: String, keyPair: LumigramPGP.Sas.KeyPair) {
            self.account = account
            self.chat = chat
            self.transaction = transaction
            self.initiator = initiator
            self.ownFingerprint = ownFingerprint
            self.theirFingerprint = theirFingerprint
            self.start = start
            self.secret = keyPair.secret
            self.publicKey = keyPair.publicKey
        }

        var sasTransaction: LumigramPGP.Sas.Transaction? {
            guard let theirKey = self.theirKey else {
                return nil
            }
            return LumigramPGP.Sas.Transaction(
                id: self.transaction,
                initiatorFingerprint: self.initiator ? self.ownFingerprint : self.theirFingerprint,
                initiatorKey: self.initiator ? self.publicKey : theirKey,
                responderFingerprint: self.initiator ? self.theirFingerprint : self.ownFingerprint,
                responderKey: self.initiator ? theirKey : self.publicKey
            )
        }
    }

    private static var sessions: [String: Session] = [:]
    private static var handled = Set<String>()
    private static var contexts: [Int64: () -> AccountContext?] = [:]

    static func register(_ context: AccountContext) {
        self.contexts[context.account.peerId.toInt64()] = { [weak context] in context }
    }

    /// A protocol message the chat shows (bubbles are laid out off the main thread): handled like one that just
    /// arrived, once, while an exchange runs.
    static func shown(_ message: Message, account: Int64, chat: Int64, author: Int64?, incoming: Bool, trustedSender: Bool, id: Int32) {
        guard incoming, trustedSender, author == chat else {
            return
        }
        Queue.mainQueue().async {
            guard let context = self.contexts[account]?(), self.session(account: account, chat: chat) != nil else {
                return
            }
            self.received(message, context: context, chat: chat, id: id)
        }
    }

    private static func name(_ account: Int64, _ chat: Int64) -> String {
        return "\(account):\(chat)"
    }

    static func session(account: Int64, chat: Int64) -> Session? {
        return self.sessions[self.name(account, chat)]
    }

    private static func send(context: AccountContext, chat: Int64, text: String) {
        let _ = enqueueMessages(account: context.account, peerId: EnginePeer.Id(chat), messages: [.message(text: text, attributes: [OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews])], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    private static func keys(account: Int64, chat: Int64) -> (own: String, theirs: String)? {
        guard let own = LumigramEncryptionEngine.ownKey(account: account), own.condition == .usable, let theirs = LumigramEncryptionStore.shared(account: account).peer(chat).key else {
            return nil
        }
        return (own.info.fingerprint, theirs.fingerprint)
    }

    /// Whether emoji verification is offered in a chat: a person (not Saved Messages, not a group) whose key we have.
    static func isOffered(account: Int64, chat: Int64) -> Bool {
        return chat != account && LumigramEncryptionEngine.isUserChat(chat) && self.keys(account: account, chat: chat) != nil
    }

    /// The user started emoji verification on a contact's Encryption screen.
    static func begin(context: AccountContext, chat: Int64) -> Session? {
        let account = context.account.peerId.toInt64()
        guard let keys = self.keys(account: account, chat: chat), let keyPair = try? LumigramPGP.Sas.keyPair() else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        let transaction = bytes.map { String(format: "%02x", $0) }.joined()
        let text = Message.text(.start, transaction: transaction, ["from": keys.own, "to": keys.theirs])
        let line = String(text.split(separator: "\n")[1])
        let session = Session(account: account, chat: chat, transaction: transaction, initiator: true, ownFingerprint: keys.own, theirFingerprint: keys.theirs, start: line, keyPair: keyPair)
        self.sessions[self.name(account, chat)] = session
        self.send(context: context, chat: chat, text: text)
        return session
    }

    /// The user agreed to their request (Compare Emoji on their message): we commit to our key.
    static func accept(context: AccountContext, chat: Int64, start: Message) -> Session? {
        let account = context.account.peerId.toInt64()
        guard start.kind == .start, let keys = self.keys(account: account, chat: chat), start.json["from"] == keys.theirs, start.json["to"] == keys.own,
              let keyPair = try? LumigramPGP.Sas.keyPair(), let commitment = try? LumigramPGP.Sas.commitment(publicKey: keyPair.publicKey, start: start.line) else {
            return nil
        }
        let session = Session(account: account, chat: chat, transaction: start.transaction, initiator: false, ownFingerprint: keys.own, theirFingerprint: keys.theirs, start: start.line, keyPair: keyPair)
        self.sessions[self.name(account, chat)] = session
        self.send(context: context, chat: chat, text: Message.text(.accept, transaction: start.transaction, ["commitment": commitment]))
        return session
    }

    private static func showEmoji(_ session: Session) {
        guard let transaction = session.sasTransaction, let theirKey = session.theirKey, let emoji = try? LumigramPGP.Sas.emoji(secret: session.secret, theirKey: theirKey, transaction: transaction) else {
            self.cancel(session, context: nil)
            return
        }
        session.emoji = emoji
        session.status = .compare(emoji)
    }

    /// An incoming protocol message from the contact, in the order the chat received them.
    static func received(_ message: Message, context: AccountContext, chat: Int64, id: Int32) {
        let account = context.account.peerId.toInt64()
        guard self.handled.insert("\(account):\(chat):\(id)").inserted, let session = self.session(account: account, chat: chat), session.transaction == message.transaction else {
            return
        }
        switch (message.kind, session.initiator) {
        case (.accept, true):
            guard session.commitment == nil, let commitment = message.json["commitment"], commitment.count == 64 else {
                return self.cancel(session, context: context)
            }
            session.commitment = commitment
            self.send(context: context, chat: chat, text: Message.text(.key, transaction: session.transaction, ["key": session.publicKey]))
        case (.key, true):
            guard let commitment = session.commitment, session.theirKey == nil, let key = message.json["key"],
                  (try? LumigramPGP.Sas.checkCommitment(publicKey: key, start: session.start, commitment: commitment)) == true else {
                return self.cancel(session, context: context)
            }
            session.theirKey = key
            self.showEmoji(session)
        case (.key, false):
            guard session.theirKey == nil, let key = message.json["key"] else {
                return self.cancel(session, context: context)
            }
            session.theirKey = key
            self.send(context: context, chat: chat, text: Message.text(.key, transaction: session.transaction, ["key": session.publicKey]))
            self.showEmoji(session)
        case (.mac, _):
            guard let transaction = session.sasTransaction, let theirKey = session.theirKey, let mac = message.json["mac"],
                  (try? LumigramPGP.Sas.verifyMac(secret: session.secret, theirKey: theirKey, transaction: transaction, sender: session.theirFingerprint, receiver: session.ownFingerprint, mac: mac)) == true else {
                session.status = .mismatch
                return self.end(session)
            }
            session.theirMacOK = true
            self.finishIfDone(session)
        case (.cancel, _):
            session.status = .cancelled
            self.end(session)
        default:
            self.cancel(session, context: context)
        }
    }

    /// The user saw the same emoji on both phones.
    static func confirm(_ session: Session, context: AccountContext) {
        guard case let .compare(emoji) = session.status, let transaction = session.sasTransaction, let theirKey = session.theirKey,
              let mac = try? LumigramPGP.Sas.mac(secret: session.secret, theirKey: theirKey, transaction: transaction, sender: session.ownFingerprint, receiver: session.theirFingerprint) else {
            return
        }
        session.userConfirmed = true
        session.status = .confirmed(emoji)
        self.send(context: context, chat: session.chat, text: Message.text(.mac, transaction: session.transaction, ["mac": mac]))
        self.finishIfDone(session)
    }

    private static func finishIfDone(_ session: Session) {
        guard session.userConfirmed, session.theirMacOK else {
            return
        }
        // Their key must still be the one compared: a key change during the exchange verifies nothing.
        LumigramEncryptionStore.shared(account: session.account).update(session.chat) { entry in
            if entry.key?.fingerprint == session.theirFingerprint {
                entry.verified = true
                entry.replaced = nil
            }
        }
        LumigramEncryptionEngine.forgetDecrypted()
        session.status = .verified
        self.end(session)
    }

    /// Stops the exchange (They Don't Match, or something didn't add up) and tells the other side.
    static func cancel(_ session: Session, context: AccountContext?) {
        if let context {
            self.send(context: context, chat: session.chat, text: Message.text(.cancel, transaction: session.transaction))
        }
        if session.status != .mismatch {
            session.status = .cancelled
        }
        self.end(session)
    }

    private static func end(_ session: Session) {
        session.secret = ""
        if self.sessions[self.name(session.account, session.chat)] === session {
            self.sessions[self.name(session.account, session.chat)] = nil
        }
    }

    /// What the chat shows for a protocol message.
    static func shownText(_ message: Message, incoming: Bool, strings: LumigramStrings) -> String {
        switch message.kind {
        case .start:
            return incoming ? strings.sasRequested : strings.sasStarted
        case .accept, .key:
            return strings.sasRunning
        case .mac:
            return strings.sasConfirmed
        case .cancel:
            return strings.sasStopped
        }
    }
}

/// The 64 emoji Matrix uses for short authentication strings, with their names.
let lumigramSasEmoji: [(String, String, String)] = [
    ("🐶", "Dog", "狗"), ("🐱", "Cat", "猫"), ("🦁", "Lion", "狮子"), ("🐎", "Horse", "马"),
    ("🦄", "Unicorn", "独角兽"), ("🐷", "Pig", "猪"), ("🐘", "Elephant", "大象"), ("🐰", "Rabbit", "兔子"),
    ("🐼", "Panda", "熊猫"), ("🐓", "Rooster", "公鸡"), ("🐧", "Penguin", "企鹅"), ("🐢", "Turtle", "乌龟"),
    ("🐟", "Fish", "鱼"), ("🐙", "Octopus", "章鱼"), ("🦋", "Butterfly", "蝴蝶"), ("🌷", "Flower", "花"),
    ("🌳", "Tree", "树"), ("🌵", "Cactus", "仙人掌"), ("🍄", "Mushroom", "蘑菇"), ("🌏", "Globe", "地球"),
    ("🌙", "Moon", "月亮"), ("☁️", "Cloud", "云"), ("🔥", "Fire", "火"), ("🍌", "Banana", "香蕉"),
    ("🍎", "Apple", "苹果"), ("🍓", "Strawberry", "草莓"), ("🌽", "Corn", "玉米"), ("🍕", "Pizza", "披萨"),
    ("🎂", "Cake", "蛋糕"), ("❤️", "Heart", "心"), ("😀", "Smiley", "笑脸"), ("🤖", "Robot", "机器人"),
    ("🎩", "Hat", "帽子"), ("👓", "Glasses", "眼镜"), ("🔧", "Spanner", "扳手"), ("🎅", "Santa", "圣诞老人"),
    ("👍", "Thumbs Up", "赞"), ("☂️", "Umbrella", "伞"), ("⌛", "Hourglass", "沙漏"), ("⏰", "Clock", "时钟"),
    ("🎁", "Gift", "礼物"), ("💡", "Light Bulb", "灯泡"), ("📕", "Book", "书"), ("✏️", "Pencil", "铅笔"),
    ("📎", "Paperclip", "回形针"), ("✂️", "Scissors", "剪刀"), ("🔒", "Lock", "锁"), ("🔑", "Key", "钥匙"),
    ("🔨", "Hammer", "锤子"), ("☎️", "Telephone", "电话"), ("🏁", "Flag", "旗帜"), ("🚂", "Train", "火车"),
    ("🚲", "Bicycle", "自行车"), ("✈️", "Aeroplane", "飞机"), ("🚀", "Rocket", "火箭"), ("🏆", "Trophy", "奖杯"),
    ("⚽", "Ball", "球"), ("🎸", "Guitar", "吉他"), ("🎺", "Trumpet", "喇叭"), ("🔔", "Bell", "铃铛"),
    ("⚓", "Anchor", "锚"), ("🎧", "Headphones", "耳机"), ("📁", "Folder", "文件夹"), ("📌", "Pin", "图钉"),
]

/// The emoji to compare, with They Match and They Don't Match.
final class LumigramSasScreen: ViewController {
    private let context: AccountContext
    private let session: LumigramSAS.Session
    private let strings: LumigramStrings
    private let statusLabel = UILabel()
    private let emojiLabel = UILabel()
    private let namesLabel = UILabel()
    private let matchButton = UIButton(type: .system)
    private let differButton = UIButton(type: .system)
    private var lastLayout: ContainerViewLayout?

    init(context: AccountContext, session: LumigramSAS.Session) {
        self.context = context
        self.session = session
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.strings = LumigramStrings(presentationData.strings)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: presentationData))
        self.title = self.strings.compareEmoji
        session.changed = { [weak self] status in
            Queue.mainQueue().async {
                self?.update(status)
            }
        }
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = .systemBackground
        for label in [self.statusLabel, self.emojiLabel, self.namesLabel] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = .label
            self.displayNode.view.addSubview(label)
        }
        self.statusLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.emojiLabel.font = UIFont.systemFont(ofSize: 40.0)
        self.namesLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        self.namesLabel.textColor = .secondaryLabel
        self.matchButton.setTitle(self.strings.theyMatch, for: .normal)
        self.differButton.setTitle(self.strings.theyDontMatch, for: .normal)
        self.differButton.setTitleColor(.systemRed, for: .normal)
        self.matchButton.addTarget(self, action: #selector(self.matchPressed), for: .touchUpInside)
        self.differButton.addTarget(self, action: #selector(self.differPressed), for: .touchUpInside)
        self.displayNode.view.addSubview(self.matchButton)
        self.displayNode.view.addSubview(self.differButton)
        self.displayNodeDidLoad()
        self.update(self.session.status)
    }

    private func update(_ status: LumigramSAS.Status) {
        var emoji: [Int] = []
        switch status {
        case .waiting:
            self.statusLabel.text = self.strings.sasWaiting
        case let .compare(indices):
            self.statusLabel.text = self.strings.sasCompare
            emoji = indices
        case let .confirmed(indices):
            self.statusLabel.text = self.strings.sasWaitingForThem
            emoji = indices
        case .verified:
            self.statusLabel.text = self.strings.codesMatch
        case .cancelled:
            self.statusLabel.text = self.strings.sasStopped
        case .mismatch:
            self.statusLabel.text = self.strings.codesDiffer
        }
        let shown = emoji.compactMap { $0 < lumigramSasEmoji.count ? lumigramSasEmoji[$0] : nil }
        self.emojiLabel.text = shown.map(\.0).joined(separator: " ")
        self.namesLabel.text = shown.map { self.strings.text($0.1, zh: $0.2) }.joined(separator: " · ")
        let comparing: Bool
        if case .compare = status {
            comparing = true
        } else {
            comparing = false
        }
        self.matchButton.isHidden = !comparing
        self.differButton.isHidden = !comparing
        if let layout = self.lastLayout {
            self.containerLayoutUpdated(layout, transition: .immediate)
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.lastLayout = layout
        let width = layout.size.width - 48.0
        var y = self.navigationLayout(layout: layout).navigationFrame.maxY + 32.0
        for view in [self.statusLabel, self.emojiLabel, self.namesLabel] as [UIView] {
            let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            view.frame = CGRect(x: 24.0, y: y, width: width, height: size.height)
            y += size.height + 20.0
        }
        self.matchButton.frame = CGRect(x: 24.0, y: y + 12.0, width: width, height: 44.0)
        self.differButton.frame = CGRect(x: 24.0, y: y + 64.0, width: width, height: 44.0)
    }

    @objc private func matchPressed() {
        LumigramSAS.confirm(self.session, context: self.context)
    }

    @objc private func differPressed() {
        self.session.status = .mismatch
        LumigramSAS.cancel(self.session, context: self.context)
    }
}
