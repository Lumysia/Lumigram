import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

private func key(_ fingerprint: String, _ id: Int32?, publicKey: String? = nil) -> LumigramPeerKey.Key {
    return LumigramPeerKey.Key(fingerprint: fingerprint, publicKey: publicKey ?? "key \(fingerprint)", messageId: id)
}

private func agreed(_ fingerprint: String) -> LumigramPeerKey {
    var entry = LumigramPeerKey()
    entry.key = key(fingerprint, 10)
    entry.enabled = true
    entry.sentOwnKey = "OWN"
    return entry
}

final class ChatStateTests: XCTestCase {
    func testNoKeyOrNoAgreementSendsAsTyped() {
        XCTAssertEqual(LumigramEncryptionRules.chatState(LumigramPeerKey(), own: .usable), .off)
        var offered = LumigramPeerKey()
        offered.key = key("A", 10)
        XCTAssertEqual(LumigramEncryptionRules.chatState(offered, own: .usable), .off, "a stranger's key alone doesn't encrypt")
        XCTAssertFalse(LumigramEncryptionRules.isEncrypted(offered))
    }

    func testAgreedChatEncrypts() {
        XCTAssertEqual(LumigramEncryptionRules.chatState(agreed("A"), own: .usable), .on)
        var paused = agreed("A")
        paused.pending = key("B", 20)
        XCTAssertEqual(LumigramEncryptionRules.chatState(paused, own: .usable), .paused)
    }

    /// H4: a missing or expired own key never turns an encrypted chat into a plain one.
    func testMissingOrExpiredOwnKeyRefusesInsteadOfPlaintext() {
        for own in [LumigramOwnKeyCondition.missing, .expired, .unusable] {
            XCTAssertEqual(LumigramEncryptionRules.chatState(agreed("A"), own: own), .unavailable, "\(own)")
        }
        XCTAssertTrue(LumigramEncryptionRules.isEncrypted(agreed("A")))
    }

    func testSendUnencryptedAndLostChats() {
        var plain = agreed("A")
        plain.sendUnencrypted = true
        XCTAssertEqual(LumigramEncryptionRules.chatState(plain, own: .missing), .off)
        var lost = LumigramPeerKey()
        lost.lost = true
        XCTAssertEqual(LumigramEncryptionRules.chatState(lost, own: .usable), .unavailable)
        XCTAssertTrue(LumigramEncryptionRules.isEncrypted(lost))
    }

    func testFilesFromTheFirstVersionKeepTheirChatsEncrypted() throws {
        let json = #"{"1":{"key":{"fingerprint":"A","publicKey":"k"},"retired":[],"verified":true,"sentOwnKey":"OWN","enabled":false,"sendUnencrypted":false},"2":{"key":{"fingerprint":"B","publicKey":"k"}}}"#
        let decoded = try JSONDecoder().decode([String: LumigramPeerKey].self, from: Data(json.utf8))
        XCTAssertEqual(LumigramEncryptionRules.chatState(decoded["1"]!, own: .usable), .on, "our key was sent there: agreed")
        XCTAssertEqual(LumigramEncryptionRules.chatState(decoded["2"]!, own: .usable), .off, "only their key arrived: an offer")
        XCTAssertNil(decoded["1"]!.key?.messageId)
        let again = try JSONDecoder().decode([String: LumigramPeerKey].self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(again, decoded)
    }
}

final class KeyMessageTests: XCTestCase {
    /// M7: a stranger's key is an offer; it encrypts only after the user turns encryption on.
    func testStrangersKeyIsOnlyAnOffer() {
        var entry = LumigramPeerKey()
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a", messageId: 5), .offered)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .off)
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN")
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
        XCTAssertEqual(entry.sentOwnKey, "OWN")
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a", messageId: 5), .inUse(verified: false))
    }

    /// M2: a new device shows the newest key message first; an older one scrolled to later is history.
    func testOrderFollowsMessageIdsNotDisplay() {
        var entry = LumigramPeerKey()
        entry.enabled = true
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "n", messageId: 200), .inUse(verified: false))
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "OLD", publicKey: "o", messageId: 100), .earlier)
        XCTAssertNil(entry.pending)
        XCTAssertEqual(entry.key?.fingerprint, "NEW")
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
    }

    func testOnlyTheNewestChangedKeyWaits() {
        var entry = agreed("A")
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "C", publicKey: "c", messageId: 300), .changed)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "b", messageId: 250), .earlier)
        XCTAssertEqual(entry.pending?.fingerprint, "C")
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "D", publicKey: "d", messageId: 400), .changed)
        XCTAssertEqual(entry.pending?.fingerprint, "D")
    }

    /// M1: keeping the current key puts the new one out of reach; it never comes back as trusted on its own.
    func testKeepCurrentKey() {
        var entry = agreed("A")
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "X", publicKey: "x", messageId: 50), .changed)
        LumigramEncryptionRules.keepCurrentKey(&entry)
        XCTAssertNil(entry.pending)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "X", publicKey: "x", messageId: 50), .rejected)
        XCTAssertNil(entry.pending)
        XCTAssertEqual(entry.key?.fingerprint, "A")
    }

    /// M1: after "Forget Their Key" the next key message shown isn't trusted when it was one of the known keys.
    func testForgetDoesNotRetrustTheRejectedKey() {
        var entry = agreed("A")
        let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "X", publicKey: "x", messageId: 50)
        LumigramEncryptionRules.forget(&entry)
        XCTAssertEqual(entry.rejected.sorted(), ["A", "X"])
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .off)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "X", publicKey: "x", messageId: 50), .rejected)
        XCTAssertNil(entry.key)
        XCTAssertEqual(entry.pending?.fingerprint, "X", "offered for an explicit choice only")
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .off)
        LumigramEncryptionRules.useNewKey(&entry)
        XCTAssertEqual(entry.key?.fingerprint, "X")
        XCTAssertFalse(entry.rejected.contains("X"))
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .off, "and still needs turning on")
    }

    func testUseNewKeyRetiresTheOldOne() {
        var entry = agreed("A")
        entry.verified = true
        let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "b", messageId: 60)
        LumigramEncryptionRules.useNewKey(&entry)
        XCTAssertEqual(entry.key, key("B", 60, publicKey: "b"))
        XCTAssertFalse(entry.verified)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a", messageId: 10), .earlier)
        XCTAssertNil(entry.pending)
    }

    /// L3: a newer copy of the same key (renewed expiry) replaces the stored copy; an older one doesn't.
    func testSameFingerprintUpdatesTheStoredKey() {
        var entry = agreed("A")
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "renewed", messageId: 90), .inUse(verified: false))
        XCTAssertEqual(entry.key?.publicKey, "renewed")
        let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "stale", messageId: 5)
        XCTAssertEqual(entry.key?.publicKey, "renewed")
    }
}
