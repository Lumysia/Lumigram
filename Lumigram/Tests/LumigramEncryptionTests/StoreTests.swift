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
        LumigramEncryptedChats.encrypt = nil
        LumigramEncryptedChats.set([], account: self.account)
    }

    private func item(_ text: String, media: Bool = false, file: String? = nil, mime: String? = nil) -> LumigramEncryptedChats.Outgoing {
        return LumigramEncryptedChats.Outgoing(text: text, hasMedia: media, fileName: file, mimeType: mime)
    }

    func testOutsideEncryptedChatsEverythingGoes() {
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item("hello", media: true)], account: self.account, peerId: 6))
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item("hello")], account: self.account + 1, peerId: 5))
    }

    /// Captions, comments, photos and files are held back and handed over to be encrypted; nothing plain goes out.
    func testPlainTextAndMediaAreHandedOverToEncrypt() {
        var handed: [[Any]] = []
        LumigramEncryptedChats.encrypt = { _, _, messages, oneOff in
            XCTAssertFalse(oneOff)
            handed.append(messages)
        }
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item("secret caption", media: true)], account: self.account, peerId: 5, messages: ["a"]))
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item(""), self.item("comment")], account: self.account, peerId: 5, messages: ["b"]))
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item("", media: true, file: "IMG.jpg", mime: "image/jpeg")], account: self.account, peerId: 5, messages: ["c"]))
        XCTAssertEqual(handed.count, 3)
        // Without anyone to encrypt (extensions), it is simply refused.
        LumigramEncryptedChats.encrypt = nil
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item("secret")], account: self.account, peerId: 5, messages: ["d"]))
    }

    /// OpenPGP goes as it is: an armored message, a bare key, our key message, an OpenPGP file without a caption.
    func testOpenPGPPassesThrough() {
        LumigramEncryptedChats.encrypt = { _, _, _, _ in XCTFail("nothing to encrypt") }
        let key = "-----BEGIN PGP PUBLIC KEY BLOCK-----\nx\n-----END PGP PUBLIC KEY BLOCK-----"
        for text in [self.armored, key, "🔑 My key\nFingerprint: AB\n\n" + key] {
            XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item(text)], account: self.account, peerId: 5), text)
        }
        for (name, mime) in [("encrypted.pgp", "application/pgp-encrypted"), ("notes.txt.gpg", "application/octet-stream"), ("x.asc", "text/plain")] {
            XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item("", media: true, file: name, mime: mime)], account: self.account, peerId: 5))
        }
    }

    /// Plain text riding along with OpenPGP is still plain text.
    func testPlainTextAroundOpenPGPIsHeldBack() {
        var handed = 0
        LumigramEncryptedChats.encrypt = { _, _, _, _ in handed += 1 }
        let key = "-----BEGIN PGP PUBLIC KEY BLOCK-----\nx\n-----END PGP PUBLIC KEY BLOCK-----"
        let texts = [self.armored + "\nps: the secret", "secret\n" + self.armored, "my secret " + key, "🔑 ok\n" + key + "\nsecret after"]
        for text in texts {
            XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item(text)], account: self.account, peerId: 5, messages: [text]), text)
        }
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item("caption", media: true, file: "a.pgp", mime: "application/pgp-encrypted")], account: self.account, peerId: 5, messages: ["x"]))
        XCTAssertEqual(handed, texts.count + 1)
    }

    /// "Send Without Encrypting": the one next message the user confirmed, and only for a short time.
    func testSendWithoutEncryptingIsOneMessage() {
        LumigramEncryptedChats.encrypt = { _, _, _, _ in }
        XCTAssertFalse(LumigramEncryptedChats.hasPlainOnce(account: self.account, peerId: 5))
        LumigramEncryptedChats.allowPlainOnce(account: self.account, peerId: 5)
        XCTAssertTrue(LumigramEncryptedChats.hasPlainOnce(account: self.account, peerId: 5))
        XCTAssertFalse(LumigramEncryptedChats.hasPlainOnce(account: self.account, peerId: 6))
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item("hello")], account: self.account, peerId: 5, messages: ["m"]))
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item("again")], account: self.account, peerId: 5, messages: ["m"]))
    }

    /// "Send Encrypted" in a chat that doesn't encrypt: the next message is held back and handed over as a one-off,
    /// once; the one after goes as typed.
    func testSendEncryptedIsOneMessage() {
        var oneOffs: [Bool] = []
        LumigramEncryptedChats.encrypt = { _, _, _, oneOff in oneOffs.append(oneOff) }
        LumigramEncryptedChats.allowEncryptOnce(account: self.account, peerId: 6)
        XCTAssertTrue(LumigramEncryptedChats.hasEncryptOnce(account: self.account, peerId: 6))
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([self.item("hello", media: true)], account: self.account, peerId: 6, messages: ["m"]))
        XCTAssertEqual(oneOffs, [true])
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item("again")], account: self.account, peerId: 6, messages: ["m"]))
        // Already OpenPGP: nothing to do, and the choice stays for the message it was made for.
        LumigramEncryptedChats.allowEncryptOnce(account: self.account, peerId: 6)
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([self.item(self.armored)], account: self.account, peerId: 6, messages: ["m"]))
        XCTAssertTrue(LumigramEncryptedChats.takeEncryptOnce(account: self.account, peerId: 6))
        XCTAssertFalse(LumigramEncryptedChats.takeEncryptOnce(account: self.account, peerId: 6))
    }
}
