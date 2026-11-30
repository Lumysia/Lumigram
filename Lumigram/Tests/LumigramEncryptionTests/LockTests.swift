import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

/// One state per chat, the same three words everywhere: Encrypted, Not encrypted, Waiting for their key.
final class LockTests: XCTestCase {
    func testInvitingWaitsThenTheirKeyTurnsItOnByItself() {
        var entry = LumigramPeerKey()
        XCTAssertEqual(LumigramEncryptionRules.lock(entry), .notEncrypted)
        // The user tapped the lock with no key of theirs known: our key goes out, an invitation.
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        XCTAssertEqual(LumigramEncryptionRules.lock(entry), .waiting)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .off, "nothing to encrypt to yet")
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 5, autoAccept: true)
        XCTAssertEqual(LumigramEncryptionRules.lock(entry), .encrypted)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
    }

    func testTheirKeyWithoutAnInvitationOnlyMakesTheLockAvailable() {
        var entry = LumigramPeerKey()
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 5, autoAccept: true)
        XCTAssertEqual(LumigramEncryptionRules.lock(entry), .notEncrypted)
        XCTAssertEqual(LumigramEncryptionRules.turnOnAction(entry, own: .usable, keySync: false), .sendKey)
        XCTAssertFalse(LumigramEncryptionRules.turnsOnWithoutSending(entry, ownVersion: "OWN"), "our key still has to go")
    }

    func testOffAndOnAgainIsOneTapWithNothingSent() {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 5)
        LumigramEncryptionRules.turnOff(&entry)
        XCTAssertEqual(LumigramEncryptionRules.lock(entry), .notEncrypted)
        XCTAssertEqual(entry.sentOwnKey, "OWN", "the exchange is remembered")
        XCTAssertTrue(LumigramEncryptionRules.turnsOnWithoutSending(entry, ownVersion: "OWN"))
        // Waiting turned off is Not encrypted too, and the invitation that went out stays sent.
        var waiting = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&waiting, ownFingerprint: "OWN", strict: false)
        LumigramEncryptionRules.turnOff(&waiting)
        XCTAssertEqual(LumigramEncryptionRules.lock(waiting), .notEncrypted)
        XCTAssertFalse(LumigramEncryptionRules.turnsOnWithoutSending(waiting, ownVersion: "OWN"), "their key isn't known: ask again")
    }

    func testUnreadableKeysStayEncryptedAndTurnOffClearsThem() {
        var lost = LumigramPeerKey()
        lost.lost = true
        XCTAssertEqual(LumigramEncryptionRules.lock(lost), .encrypted, "nothing leaves in plain text by mistake")
        LumigramEncryptionRules.turnOff(&lost)
        XCTAssertEqual(LumigramEncryptionRules.lock(lost), .notEncrypted)
    }

    func testGroupLock() {
        var group = LumigramPeerKey()
        LumigramEncryptionRules.turnOnGroup(&group, ownFingerprint: "OWN")
        var member = LumigramPeerKey()
        XCTAssertEqual(LumigramEncryptionRules.groupLock(group, members: nil), .encrypted, "the list isn't known yet")
        XCTAssertEqual(LumigramEncryptionRules.groupLock(group, members: [member]), .waiting)
        member.key = LumigramPeerKey.Key(fingerprint: "M", publicKey: "pub-M", messageId: 1)
        XCTAssertEqual(LumigramEncryptionRules.groupLock(group, members: [member]), .encrypted)
        group.strict = true
        XCTAssertEqual(LumigramEncryptionRules.groupLock(group, members: [member]), .waiting, "strict: nobody trusted yet")
        LumigramEncryptionRules.turnOff(&group)
        XCTAssertEqual(LumigramEncryptionRules.groupLock(group, members: [member]), .notEncrypted)
        XCTAssertTrue(LumigramEncryptionRules.turnsOnWithoutSending(group, ownVersion: "OWN"))
    }

    func testEveryFieldIsStored() throws {
        var entry = LumigramPeerKey()
        entry.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "pub-A", messageId: 1)
        entry.pending = LumigramPeerKey.Key(fingerprint: "B", publicKey: "pub-B", messageId: 2)
        entry.replaced = LumigramPeerKey.Key(fingerprint: "C", publicKey: "pub-C", messageId: nil)
        entry.retiredKeys = [LumigramPeerKey.Key(fingerprint: "D", publicKey: "pub-D", messageId: nil)]
        entry.rejected = ["E"]
        entry.verified = true
        entry.trusted = true
        entry.strict = true
        entry.sentOwnKey = "OWN+pq"
        entry.lost = true
        entry.isGroup = true
        let decoded = try JSONDecoder().decode(LumigramPeerKey.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded, entry)
        XCTAssertFalse(decoded.enabled, "a sent key doesn't turn a chat on")
    }

    func testLockWords() {
        XCTAssertEqual(LumigramEncryptionStrings(languageCode: "en").lock(.encrypted), "Encrypted")
        XCTAssertEqual(LumigramEncryptionStrings(languageCode: "en").lock(.notEncrypted), "Not encrypted")
        XCTAssertEqual(LumigramEncryptionStrings(languageCode: "en").lock(.waiting), "Waiting for their key")
        XCTAssertEqual(LumigramEncryptionStrings(languageCode: "zh-Hans").lock(.encrypted), "已加密")
    }

    func testInputLockOnlyWhereChatsEncrypt() {
        defer {
            LumigramEncryption.lock = nil
        }
        LumigramEncryption.lock = { _, chat in chat == 5 ? .waiting : nil }
        var refreshed = 0
        XCTAssertEqual(lumigramInputLock(account: 1, chat: 5, isChannel: false, refresh: { refreshed += 1 }), LumigramChatLock.waiting.rawValue)
        XCTAssertNil(lumigramInputLock(account: 1, chat: 5, isChannel: true, refresh: {}), "channels have no lock")
        XCTAssertNil(lumigramInputLock(account: 1, chat: 6, isChannel: false, refresh: {}))
        LumigramEncryption.lockChanged(account: 1)
        XCTAssertEqual(refreshed, 1)
        LumigramEncryption.lockChanged(account: 2)
        XCTAssertEqual(refreshed, 1)
    }

    func testResetForgetsEncryptedChats() {
        LumigramEncryptedChats.set([5], account: 7_000_003)
        XCTAssertTrue(LumigramEncryptedChats.contains(5))
        LumigramEncryptedChats.removeAll()
        XCTAssertFalse(LumigramEncryptedChats.contains(5))
    }
}
