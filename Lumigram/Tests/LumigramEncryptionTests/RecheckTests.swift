import XCTest
@testable import LumigramEncryptionRules
import LumigramBase
import LumigramCore

/// The re-check of the second review's fixes: what LumigramUI decided goes through the guard once (N1), Send As
/// yourself isn't refused (N2), one-off choices belong to their send (N5), ids the server chose don't block later
/// keys (M3), and a leaked key's mark and a vouched switch are kept (L9).
final class DecidedSendTests: XCTestCase {
    private let account: Int64 = 7_100_009

    override func tearDown() {
        LumigramEncryptedChats.now = Date.init
        LumigramEncryptedChats.encrypt = nil
        LumigramEncryptedChats.set([], account: self.account)
    }

    func testAnOpenPGPFileSentAsItIsGoesOnceAndNeverLoops() {
        LumigramEncryptedChats.set([5], account: self.account)
        var handedOver = 0
        LumigramEncryptedChats.encrypt = { _, _, _, _ in handedOver += 1 }
        // What LumigramEncryptedSend sends for a real GnuPG file: the file unchanged, its caption encrypted.
        let file = LumigramEncryptedChats.Outgoing(text: "", hasMedia: true, fileName: "notes.txt.gpg", mimeType: "application/octet-stream")
        let caption = LumigramEncryptedChats.Outgoing(text: "-----BEGIN PGP MESSAGE-----\nx\n-----END PGP MESSAGE-----", hasMedia: false, fileName: nil, mimeType: nil)
        LumigramEncryptedChats.decide([file, caption], .pass, account: self.account, peerId: 5)
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([file, caption], account: self.account, peerId: 5, messages: ["file", "caption"]))
        XCTAssertEqual(handedOver, 0, "not handed back")
        // The decision was used up: the same file from elsewhere is handed over again, once.
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([file], account: self.account, peerId: 5, messages: ["file"]))
        XCTAssertEqual(handedOver, 1)
    }

    func testDecisionsAreForThatChatAndThoseMessagesOnly() {
        LumigramEncryptedChats.set([5, 6], account: self.account)
        LumigramEncryptedChats.encrypt = { _, _, _, _ in }
        let plain = LumigramEncryptedChats.Outgoing(text: "hello", hasMedia: false, fileName: nil, mimeType: nil)
        LumigramEncryptedChats.decide([plain], .pass, account: self.account, peerId: 5)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([plain], account: self.account, peerId: 6, messages: ["m"]))
        let other = LumigramEncryptedChats.Outgoing(text: "hello!", hasMedia: false, fileName: nil, mimeType: nil)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([other], account: self.account, peerId: 5, messages: ["m"]))
        // Sent as someone else, the same text isn't covered.
        let asChannel = LumigramEncryptedChats.Outgoing(text: "hello", hasMedia: false, fileName: nil, mimeType: nil, hasOtherContent: true)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([asChannel], account: self.account, peerId: 5, messages: ["m"]))
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([plain], account: self.account, peerId: 5, messages: ["m"]))
    }

    func testAnUnusedDecisionExpires() {
        var now = Date(timeIntervalSince1970: 1000)
        LumigramEncryptedChats.now = { now }
        LumigramEncryptedChats.set([5], account: self.account)
        LumigramEncryptedChats.encrypt = { _, _, _, _ in }
        let plain = LumigramEncryptedChats.Outgoing(text: "hello", hasMedia: false, fileName: nil, mimeType: nil)
        LumigramEncryptedChats.decide([plain], .pass, account: self.account, peerId: 5)
        now = now.addingTimeInterval(LumigramEncryptedChats.decidedLifetime + 1)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([plain], account: self.account, peerId: 5, messages: ["m"]))
    }

    func testSendEncryptedTextIsHandedOverWithItsChoice() {
        var oneOffs: [Bool] = []
        LumigramEncryptedChats.encrypt = { _, _, _, oneOff in oneOffs.append(oneOff) }
        let long = LumigramEncryptedChats.Outgoing(text: String(repeating: "a", count: 5000), hasMedia: false, fileName: nil, mimeType: nil)
        LumigramEncryptedChats.decide([long], .encryptOnce, account: self.account, peerId: 8)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([long], account: self.account, peerId: 8, messages: ["m"]))
        XCTAssertEqual(oneOffs, [true])
        // A later message to that chat (which doesn't encrypt) goes as it is.
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([long], account: self.account, peerId: 8, messages: ["m"]))
    }

    func testSendAsYourselfIsNotSomeoneElse() {
        XCTAssertFalse(LumigramEncryptedChats.sendsAsSomeoneElse(sendAs: self.account, account: self.account))
        XCTAssertFalse(LumigramEncryptedChats.sendsAsSomeoneElse(sendAs: nil, account: self.account))
        XCTAssertTrue(LumigramEncryptedChats.sendsAsSomeoneElse(sendAs: -100_123, account: self.account))
    }

    func testSendWithoutEncryptionIsUsedOnce() {
        LumigramEncryptedChats.allowPlainOnce(account: self.account, peerId: 5)
        XCTAssertTrue(LumigramEncryptedChats.takePlainOnceChoice(account: self.account, peerId: 5))
        XCTAssertFalse(LumigramEncryptedChats.takePlainOnceChoice(account: self.account, peerId: 5))
    }

    func testSendWithoutEncryptionDoesNotWaitForALaterSend() {
        var now = Date(timeIntervalSince1970: 1000)
        LumigramEncryptedChats.now = { now }
        LumigramEncryptedChats.allowPlainOnce(account: self.account, peerId: 5)
        now = now.addingTimeInterval(LumigramEncryptedChats.plainOnceLifetime + 1)
        XCTAssertFalse(LumigramEncryptedChats.takePlainOnceChoice(account: self.account, peerId: 5))
    }
}

final class ServerIdTests: XCTestCase {
    override func tearDown() {
        LumigramEncryptionRules.now = { Int32(clamping: Int64(Date().timeIntervalSince1970)) }
    }

    func testAForgedHugeIdDoesNotBlockALaterKey() {
        LumigramEncryptionRules.now = { 2_000_000 }
        var entry = LumigramPeerKey()
        // The server delivers a planted key with the largest id and a date far ahead.
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "EVIL", publicKey: "evil", messageId: Int32.max, date: 9_000_000, autoAccept: true)
        XCTAssertEqual(entry.key?.date, 2_000_000, "a date from the future counts as now")
        LumigramEncryptionRules.now = { 2_000_100 }
        let bubble = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "REAL", publicKey: "real", messageId: 1_000, date: 2_000_050, autoAccept: true)
        XCTAssertEqual(bubble, .switched)
        XCTAssertEqual(entry.key?.fingerprint, "REAL")
    }

    func testAnOlderMessageIsStillEarlier() {
        LumigramEncryptionRules.now = { 2_000_000 }
        var entry = LumigramPeerKey()
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "new", messageId: 200, date: 1_900_000, autoAccept: true)
        let bubble = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "OLD", publicKey: "old", messageId: 100, date: 1_800_000, autoAccept: true)
        XCTAssertEqual(bubble, .earlier)
        XCTAssertEqual(entry.key?.fingerprint, "NEW")
    }

    func testAMergedKeyKeepsItsIdSpace() {
        LumigramEncryptionRules.now = { 2_000_000 }
        var entry = LumigramPeerKey()
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a1", messageId: 3_100, space: 42, date: 1_900_000)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a2", messageId: 500_000, space: 0, date: 1_900_100, merge: { stored, incoming in stored + incoming })
        XCTAssertEqual(entry.key?.publicKey, "a1a2")
        XCTAssertEqual(entry.key?.space, 42)
        XCTAssertEqual(entry.key?.messageId, 3_100, "an id from another space isn't taken")
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a3", messageId: 3_200, space: 42, date: 1_900_200, merge: { stored, incoming in stored + incoming })
        XCTAssertEqual(entry.key?.messageId, 3_200)
        XCTAssertEqual(entry.key?.space, 42)
    }
}

final class VouchTraceTests: XCTestCase {
    func testAVouchedSwitchLeavesATrace() {
        var entry = LumigramPeerKey()
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "OLD", publicKey: "old", messageId: 1, autoAccept: true)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "new", messageId: 2, vouchedByCurrent: true, autoAccept: true)
        XCTAssertEqual(entry.key?.fingerprint, "NEW")
        XCTAssertEqual(entry.vouchedFrom, "OLD")
        // A change it didn't vouch for replaces the trace with the usual note.
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "OTHER", publicKey: "other", messageId: 3, autoAccept: true), .switched)
        XCTAssertNil(entry.vouchedFrom)
    }

    func testTheLeakedMarkIsStoredWithTheKey() {
        let backend = MemoryBackend()
        let own = LumigramOwnKeys(backend: backend, fingerprint: { _ in nil }, now: { 1 })
        XCTAssertTrue(own.save(secretKey: "secret A", fingerprint: "A", account: 1, synchronizable: true))
        XCTAssertTrue(own.save(secretKey: "secret B", fingerprint: "B", account: 1, synchronizable: true, unvouched: true))
        let keys = own.load(account: 1) ?? []
        XCTAssertEqual(keys.first { $0.fingerprint == "B" }?.unvouched, true)
        XCTAssertEqual(keys.first { $0.fingerprint == "A" }?.unvouched, false)
        // Moving keys to another sync setting keeps the mark.
        XCTAssertTrue(own.applySync(false, account: 1))
        XCTAssertEqual(own.load(account: 1)?.first { $0.fingerprint == "B" }?.unvouched, true)
    }
}

private final class MemoryBackend: LumigramKeyBackend {
    var stored: [Int64: [LumigramStoredKey]] = [:]

    func keys(account: Int64) -> [LumigramStoredKey]? {
        return self.stored[account] ?? []
    }

    func add(_ key: LumigramStoredKey, account: Int64) -> Bool {
        self.stored[account, default: []].append(key)
        return true
    }

    func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool {
        guard let index = self.stored[account]?.firstIndex(of: key) else {
            return false
        }
        self.stored[account]?[index].added = added
        return true
    }

    func replace(_ key: LumigramStoredKey, secretKey: String, account: Int64) -> Bool {
        guard let index = self.stored[account]?.firstIndex(of: key) else {
            return false
        }
        self.stored[account]?[index].secretKey = secretKey
        return true
    }

    func delete(_ key: LumigramStoredKey, account: Int64) -> Bool {
        guard let index = self.stored[account]?.firstIndex(of: key) else {
            return false
        }
        self.stored[account]?.remove(at: index)
        return true
    }
}
