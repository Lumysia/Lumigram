import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

final class ContactsStoreTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private let account: Int64 = 7_000_001

    override func setUp() {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumigram-store-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        self.suite = "lumigram-tests-\(UUID().uuidString)"
        self.defaults = UserDefaults(suiteName: self.suite)!
        LumigramEncryptedChats.set([], account: self.account)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.directory)
        self.defaults.removePersistentDomain(forName: self.suite)
        LumigramEncryptedChats.set([], account: self.account)
    }

    private var url: URL {
        return self.directory.appendingPathComponent("\(self.account).json")
    }

    private var retiredSwitch: LumigramRetiredSwitch {
        return LumigramRetiredSwitch(defaults: self.defaults)
    }

    private func store() -> LumigramEncryptionStore {
        return LumigramEncryptionStore(account: self.account, url: self.url, retiredSwitch: self.retiredSwitch)
    }

    private func setOldSwitch(_ value: Bool) {
        self.defaults.set(value, forKey: LumigramDefaults.key("encryptedMessages"))
    }

    func testChangesPersistAndPublishEncryptedChats() {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1) }
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [], "an offer isn't an encrypted chat")
        store.update(1) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN") }
        store.update(2) { $0.key = LumigramPeerKey.Key(fingerprint: "B", publicKey: "b", messageId: 1); $0.enabled = true; $0.sendUnencrypted = true }
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [1])
        XCTAssertTrue(LumigramEncryptedChats.contains(1))
        XCTAssertEqual(self.store().peer(1), store.peer(1))
        XCTAssertEqual(self.store().peer(1).enabled, true)
    }

    /// Chats encrypted while the old switch for the whole feature was off were sending plain text; they keep doing
    /// so until the user turns encryption on again, and only once.
    func testOldSwitchOffKeepsThoseChatsUnencrypted() {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); $0.enabled = true }
        store.update(2) { $0.key = LumigramPeerKey.Key(fingerprint: "B", publicKey: "b", messageId: 1) }
        self.setOldSwitch(false)
        LumigramEncryptedChats.set([], account: self.account) // what the old switch did
        let updated = self.store()
        XCTAssertEqual(updated.peer(1).sendUnencrypted, true)
        XCTAssertEqual(LumigramEncryptionRules.chatState(updated.peer(1), own: .usable), .off)
        XCTAssertEqual(updated.peer(2).sendUnencrypted, false, "an offer stays an offer")
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [])
        // The user turns it on again; a later load (another account not moved yet) doesn't undo that.
        updated.update(1) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN") }
        XCTAssertEqual(LumigramEncryptionRules.chatState(self.store().peer(1), own: .usable), .on)
        self.retiredSwitch.finish(accounts: [self.account, 42])
        XCTAssertNotNil(self.defaults.object(forKey: LumigramDefaults.key("encryptedMessages")), "kept until account 42 moved")
        self.retiredSwitch.finish(accounts: [self.account])
        XCTAssertNil(self.defaults.object(forKey: LumigramDefaults.key("encryptedMessages")))
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [1])
    }

    /// Where the old switch was on, nothing changes: keys and encrypted chats stay as they were.
    func testOldSwitchOnChangesNothing() {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN") }
        self.setOldSwitch(true)
        let reopened = self.store()
        XCTAssertEqual(reopened.peer(1), store.peer(1))
        XCTAssertEqual(LumigramEncryptionRules.chatState(reopened.peer(1), own: .usable), .on)
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [1])
        self.retiredSwitch.finish(accounts: [self.account, 42])
        XCTAssertNil(self.defaults.object(forKey: LumigramDefaults.key("encryptedMessages")))
    }

    /// An account whose file can't be read yet is moved when it can be, not skipped.
    func testOldSwitchWaitsForAnUnreadableFile() throws {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); $0.enabled = true }
        self.setOldSwitch(false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: self.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.url.path) }
        if (try? Data(contentsOf: self.url)) != nil {
            throw XCTSkip("running as root: the file stays readable")
        }
        let locked = self.store()
        let _ = locked.peer(1)
        self.retiredSwitch.finish(accounts: [self.account])
        XCTAssertNotNil(self.defaults.object(forKey: LumigramDefaults.key("encryptedMessages")))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.url.path)
        XCTAssertEqual(locked.peer(1).sendUnencrypted, true)
        self.retiredSwitch.finish(accounts: [self.account])
        XCTAssertNil(self.defaults.object(forKey: LumigramDefaults.key("encryptedMessages")))
    }

    /// H4: a damaged file isn't replaced by an empty store; the chats that were encrypted stay closed.
    func testDamagedFileKeepsEncryptedChatsClosed() throws {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); $0.enabled = true }
        try Data("{ not json".utf8).write(to: self.url)
        let reopened = self.store()
        XCTAssertEqual(LumigramEncryptionRules.chatState(reopened.peer(1), own: .usable), .unavailable)
        XCTAssertEqual(LumigramEncryptionRules.chatState(reopened.peer(2), own: .usable), .off)
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [1])
        let names = try FileManager.default.contentsOfDirectory(atPath: self.directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("\(self.account).unreadable-") }, "\(names)")
        // Still closed after a restart, until the user sets the chat up again.
        XCTAssertEqual(LumigramEncryptionRules.chatState(self.store().peer(1), own: .usable), .unavailable)
        reopened.update(1) { LumigramEncryptionRules.forget(&$0) }
        XCTAssertEqual(LumigramEncryptionRules.chatState(reopened.peer(1), own: .usable), .off)
    }

    /// Before the first unlock the file can't be read: nothing is overwritten and encrypted chats stay closed.
    func testUnreadableFileIsNeitherOverwrittenNorTreatedAsEmpty() throws {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); $0.enabled = true }
        let before = try Data(contentsOf: self.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: self.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.url.path) }
        if (try? Data(contentsOf: self.url)) != nil {
            throw XCTSkip("running as root: the file stays readable")
        }
        let locked = self.store()
        XCTAssertEqual(LumigramEncryptionRules.chatState(locked.peer(1), own: .usable), .unavailable)
        locked.update(3) { $0.enabled = true }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.url.path)
        XCTAssertEqual(try Data(contentsOf: self.url), before)
        XCTAssertEqual(LumigramEncryptionRules.chatState(locked.peer(1), own: .usable), .on, "read once it can be")
    }

    /// L4: concurrent changes all land, and the file ends with the last state.
    func testConcurrentUpdatesAllLand() {
        let store = self.store()
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            store.update(Int64(i % 20)) { $0.retired.append("\(i)") }
        }
        let reopened = self.store()
        XCTAssertEqual(reopened.all.values.map(\.retired.count).reduce(0, +), 200)
        XCTAssertEqual(reopened.all, store.all)
    }

    /// L4: logging out removes the account's file, set-aside copies and published chats.
    func testRemoveAllForgetsTheAccount() throws {
        let store = self.store()
        store.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); $0.enabled = true }
        try Data("x".utf8).write(to: self.directory.appendingPathComponent("\(self.account).unreadable-1.json"))
        try Data("x".utf8).write(to: self.directory.appendingPathComponent("42.json"))
        store.removeAll()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: self.directory.path), ["42.json"])
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [])
    }
}

final class PlaintextGuardTests: XCTestCase {
    private let account: Int64 = 7_000_002
    private let armored = "-----BEGIN PGP MESSAGE-----\n\nwcBMA\n-----END PGP MESSAGE-----\n"

    override func setUp() {
        LumigramEncryptedChats.set([5], account: self.account)
    }

    override func tearDown() {
        LumigramEncryptedChats.refused = nil
        LumigramEncryptedChats.set([], account: self.account)
    }

    func testOutsideEncryptedChatsEverythingGoes() {
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([("hello", true)], account: self.account, peerId: 6))
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([("hello", false)], account: self.account + 1, peerId: 5))
    }

    /// H3/M5: a caption, a share-sheet comment or any plain text is refused in an encrypted chat.
    func testPlainTextIsRefused() {
        var refusals: [LumigramEncryptedChats.Refusal] = []
        LumigramEncryptedChats.refused = { _, _, refusal, resend in
            refusals.append(refusal)
            XCTAssertNil(resend)
        }
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([("secret caption", true)], account: self.account, peerId: 5, resend: {}))
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([("", false), ("comment", false)], account: self.account, peerId: 5))
        XCTAssertEqual(refusals, [.text, .text])
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([(self.armored, false)], account: self.account, peerId: 5))
        let keyMessage = "🔑 My key\n-----BEGIN PGP PUBLIC KEY BLOCK-----\nx\n-----END PGP PUBLIC KEY BLOCK-----"
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([(keyMessage, false)], account: self.account, peerId: 5))
    }

    /// Media goes out only after the user agreed, once per agreement.
    func testMediaWaitsForTheUser() {
        var resends: [() -> Void] = []
        LumigramEncryptedChats.refused = { _, _, refusal, resend in
            XCTAssertEqual(refusal, .media)
            resends.append(resend!)
        }
        var sent = 0
        let send = { () -> Bool in
            LumigramEncryptedChats.allowsOutgoing([("", true)], account: self.account, peerId: 5, resend: { sent += 1 })
        }
        XCTAssertFalse(send())
        XCTAssertEqual(resends.count, 1)
        resends[0]()
        XCTAssertEqual(sent, 1)
        XCTAssertTrue(send(), "the agreed resend passes")
        XCTAssertFalse(send(), "the next photo asks again")
        // Without a way to ask (extensions), media is refused.
        LumigramEncryptedChats.refused = nil
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([("", true)], account: self.account, peerId: 5))
    }
}
