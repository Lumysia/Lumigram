import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

/// Regression tests for the second security review.
final class AuditTests: XCTestCase {
    private let account: Int64 = 7_100_001

    override func tearDown() {
        LumigramEncryptedChats.set([], account: self.account)
        LumigramEncryption.decryptedMediaMark = nil
    }

    /// H1: an edit in an encrypted chat never carries plain text or a new file to the server.
    func testEditsInEncryptedChatsFailClosed() {
        LumigramEncryptedChats.set([5], account: self.account)
        let armored = "-----BEGIN PGP MESSAGE-----\n\nwcBMA\n-----END PGP MESSAGE-----"
        XCTAssertFalse(LumigramEncryptedChats.allowsEdit(text: "fixed a typo", mediaChanged: false, account: self.account, peerId: 5))
        XCTAssertFalse(LumigramEncryptedChats.allowsEdit(text: "", mediaChanged: true, account: self.account, peerId: 5))
        XCTAssertFalse(LumigramEncryptedChats.allowsEdit(text: armored, mediaChanged: true, account: self.account, peerId: 5))
        XCTAssertTrue(LumigramEncryptedChats.allowsEdit(text: armored, mediaChanged: false, account: self.account, peerId: 5))
        XCTAssertTrue(LumigramEncryptedChats.allowsEdit(text: "plain chat", mediaChanged: true, account: self.account, peerId: 6))
    }

    /// H1: a file shown as its decrypted text or caption counts as decrypted, like an armored message.
    func testShownDecryptedCoversSubstitutedMessages() {
        XCTAssertTrue(lumigramIsDecrypted("-----BEGIN PGP MESSAGE-----\n\nx\n-----END PGP MESSAGE-----", account: 1, chat: 2, id: 3))
        XCTAssertFalse(lumigramIsDecrypted("hello", account: 1, chat: 2, id: 3))
        LumigramEncryption.decryptedMediaMark = { message in message.id == 3 && message.chat == 2 ? LumigramEncryption.lockMark : nil }
        XCTAssertTrue(lumigramIsDecrypted("hello", account: 1, chat: 2, id: 3))
        XCTAssertFalse(lumigramIsDecrypted("hello", account: 1, chat: 2, id: 4))
    }

    /// H2: a formatted message, an inline result or a send-as message is never let through as "already encrypted".
    func testGuardHoldsBackContentItCannotSee() {
        LumigramEncryptedChats.set([5], account: self.account)
        var held: [Any] = []
        LumigramEncryptedChats.encrypt = { _, _, messages, _ in held = messages }
        defer { LumigramEncryptedChats.encrypt = nil }
        let rich = LumigramEncryptedChats.Outgoing(text: "", hasMedia: false, fileName: nil, mimeType: nil, hasOtherContent: true)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([rich], account: self.account, peerId: 5, messages: ["rich"]))
        XCTAssertEqual(held.count, 1)
        let empty = LumigramEncryptedChats.Outgoing(text: "", hasMedia: false, fileName: nil, mimeType: nil)
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([empty], account: self.account, peerId: 5))
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([rich], account: self.account, peerId: 6), "chats that don't encrypt are untouched")
    }
}

/// H4: a "they verified your key" note offers Verify only with proof that our QR screen was scanned.
final class VerifyNoteTests: XCTestCase {
    private let check = { (secret: String, scanner: String, shown: String, mac: String) -> Bool in
        return mac == "mac(\(secret)|\(scanner)|\(shown))"
    }

    func testNoteRoundTrip() {
        let note = LumigramVerifyNote(shown: "OWN", scanner: "THEIRS", mac: "m")
        XCTAssertEqual(LumigramVerifyNote(note.text), note)
        XCTAssertEqual(LumigramVerifyNote(LumigramVerifyNote(shown: "OWN", scanner: "THEIRS", mac: nil).text)?.mac, nil)
        XCTAssertNil(LumigramVerifyNote("hello\nOWN\nTHEIRS"))
    }

    func testOnlyAScanOfOurScreenProves() {
        var now = Date(timeIntervalSince1970: 1000)
        let secrets = LumigramVerifySecrets(now: { now })
        let good = LumigramVerifyNote(shown: "OWN", scanner: "THEIRS", mac: "mac(S|THEIRS|OWN)")
        // A note signed with the stored key but without a scan (a man in the middle holding that key).
        XCTAssertFalse(secrets.proves(good, account: 1, chat: 2, own: "OWN", theirs: "THEIRS", check: self.check), "no screen shown")
        secrets.issue(account: 1, chat: 2, secret: "S", shown: "OWN")
        XCTAssertTrue(secrets.proves(good, account: 1, chat: 2, own: "OWN", theirs: "THEIRS", check: self.check))
        XCTAssertFalse(secrets.proves(LumigramVerifyNote(shown: "OWN", scanner: "THEIRS", mac: nil), account: 1, chat: 2, own: "OWN", theirs: "THEIRS", check: self.check), "no MAC")
        XCTAssertFalse(secrets.proves(LumigramVerifyNote(shown: "OWN", scanner: "THEIRS", mac: "mac(X|THEIRS|OWN)"), account: 1, chat: 2, own: "OWN", theirs: "THEIRS", check: self.check), "forged MAC")
        XCTAssertFalse(secrets.proves(good, account: 1, chat: 3, own: "OWN", theirs: "THEIRS", check: self.check), "another chat")
        XCTAssertFalse(secrets.proves(good, account: 1, chat: 2, own: "OWN", theirs: "NEW", check: self.check), "their key changed since")
        XCTAssertFalse(secrets.proves(good, account: 1, chat: 2, own: "OWN2", theirs: "THEIRS", check: self.check), "our key changed since")
        now = now.addingTimeInterval(LumigramVerifySecrets.lifetime + 1)
        XCTAssertFalse(secrets.proves(good, account: 1, chat: 2, own: "OWN", theirs: "THEIRS", check: self.check), "an old note shown again")
        now = Date(timeIntervalSince1970: 1000)
        secrets.issue(account: 1, chat: 2, secret: "S", shown: "OWN")
        secrets.use(account: 1, chat: 2)
        XCTAssertFalse(secrets.proves(good, account: 1, chat: 2, own: "OWN", theirs: "THEIRS", check: self.check), "used once")
    }
}

/// H5: a key change that took over stays visible on the lock until the user deals with it.
final class KeyChangeMarkTests: XCTestCase {
    override func tearDown() {
        LumigramEncryption.lock = nil
        LumigramEncryption.keyChanged = nil
    }

    func testLockCarriesTheChange() {
        LumigramEncryption.lock = { _, _ in .encrypted }
        var changed = true
        LumigramEncryption.keyChanged = { _, _ in changed }
        let value = lumigramChatLock(account: 1, chat: 5, isChannel: false, refresh: {})
        XCTAssertEqual(value, LumigramChatLock.encrypted.rawValue | LumigramChatLock.keyChangedFlag)
        changed = false
        XCTAssertEqual(lumigramChatLock(account: 1, chat: 5, isChannel: false, refresh: {}), LumigramChatLock.encrypted.rawValue)
    }

    func testChangeIsKeptUntilDealtWith() {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 1, autoAccept: true)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "pub-B", messageId: 2, autoAccept: true), .switched)
        XCTAssertNotNil(entry.replaced, "kept on the device even if the key message is deleted")
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "pub-B", messageId: 2, autoAccept: true), .current(verified: false))
        XCTAssertNotNil(entry.replaced)
        LumigramEncryptionRules.trust(&entry)
        XCTAssertNil(entry.replaced)
    }
}

/// M8: a chat's name in signatures is the same on every member's phone.
final class ChatNameTests: XCTestCase {
    func testNamesAgreeOnBothSides() {
        XCTAssertEqual(LumigramEncryptionRules.chatName(account: 10, chat: 20, isGroup: false), LumigramEncryptionRules.chatName(account: 20, chat: 10, isGroup: false))
        XCTAssertNotEqual(LumigramEncryptionRules.chatName(account: 10, chat: 20, isGroup: false), LumigramEncryptionRules.chatName(account: 10, chat: 30, isGroup: false))
        XCTAssertEqual(LumigramEncryptionRules.chatName(account: 10, chat: -5, isGroup: true), LumigramEncryptionRules.chatName(account: 11, chat: -5, isGroup: true))
    }
}

/// M6: Send Encrypted never runs out into a plain send; Send Without Encryption doesn't carry over.
final class OneOffTokenTests: XCTestCase {
    private let account: Int64 = 7_100_002

    override func tearDown() {
        LumigramEncryptedChats.now = Date.init
        LumigramEncryptedChats.set([], account: self.account)
    }

    func testSendEncryptedOutlivesASlowSend() {
        var now = Date(timeIntervalSince1970: 1000)
        LumigramEncryptedChats.now = { now }
        var held = 0
        LumigramEncryptedChats.encrypt = { _, _, _, oneOff in held += oneOff ? 1 : 0 }
        defer { LumigramEncryptedChats.encrypt = nil }
        LumigramEncryptedChats.allowEncryptOnce(account: self.account, peerId: 9)
        now = now.addingTimeInterval(90) // photos from iCloud
        let photo = LumigramEncryptedChats.Outgoing(text: "", hasMedia: true, fileName: "IMG.jpg", mimeType: "image/jpeg")
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([photo], account: self.account, peerId: 9, messages: ["photo"]))
        XCTAssertEqual(held, 1, "encrypted, not sent in the clear")
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([photo], account: self.account, peerId: 9, messages: ["photo"]), "used once")
    }

    func testSendWithoutEncryptionIsClearedAfterItsSend() {
        LumigramEncryptedChats.set([9], account: self.account)
        LumigramEncryptedChats.allowPlainOnce(account: self.account, peerId: 9)
        XCTAssertTrue(LumigramEncryptedChats.hasPlainOnce(account: self.account, peerId: 9))
        LumigramEncryptedChats.clearPlainOnce(account: self.account, peerId: 9)
        let text = LumigramEncryptedChats.Outgoing(text: "hi", hasMedia: false, fileName: nil, mimeType: nil)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([text], account: self.account, peerId: 9))
    }
}

/// The share extension can't encrypt: it asks before sending to an encrypted chat, and the user's choice lets exactly
/// that share through, however long it takes to prepare.
final class ShareSheetTests: XCTestCase {
    private let account: Int64 = 7_100_003

    override func setUp() {
        lumigramRegisterCore()
    }

    override func tearDown() {
        LumigramEncryptedChats.now = Date.init
        LumigramEncryptedChats.set([], account: self.account)
        LumigramEncryptedChats.clearPlainOnce(account: self.account, peerId: 9)
    }

    func testAskedOnlyForChatsThatEncrypt() {
        LumigramEncryptedChats.set([9], account: self.account)
        XCTAssertNil(LumigramShareConfirmation.needed(peerIds: [10], account: self.account, languageCode: "en"))
        XCTAssertNil(LumigramShareConfirmation.needed(peerIds: [9], account: self.account + 1, languageCode: "en"), "another account's chats")
        XCTAssertEqual(LumigramShareConfirmation.needed(peerIds: [9, 10], account: self.account, languageCode: "zh-Hans")?.sendWithoutEncrypting, "不加密发送")
    }

    func testSendWithoutEncryptionLetsThatShareThroughOnce() throws {
        var now = Date(timeIntervalSince1970: 1000)
        LumigramEncryptedChats.now = { now }
        LumigramEncryptedChats.set([9], account: self.account)
        let video = LumigramEncryptedChats.Outgoing(text: "", hasMedia: true, fileName: "IMG.mov", mimeType: "video/quicktime")
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([video], account: self.account, peerId: 9), "never in the clear unasked")
        try XCTUnwrap(LumigramShareConfirmation.needed(peerIds: [9], account: self.account, languageCode: "en")).confirm()
        XCTAssertNil(LumigramShareConfirmation.needed(peerIds: [9], account: self.account, languageCode: "en"), "not asked twice")
        now = now.addingTimeInterval(5 * 60) // converting a long video
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([video, video], account: self.account, peerId: 9), "the whole share")
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([video], account: self.account, peerId: 9), "and nothing after it")
        XCTAssertNotNil(LumigramShareConfirmation.needed(peerIds: [9], account: self.account, languageCode: "en"))
    }

    func testAnAbandonedChoiceRunsOut() throws {
        var now = Date(timeIntervalSince1970: 1000)
        LumigramEncryptedChats.now = { now }
        LumigramEncryptedChats.set([9], account: self.account)
        try XCTUnwrap(LumigramShareConfirmation.needed(peerIds: [9], account: self.account, languageCode: "en")).confirm()
        now = now.addingTimeInterval(LumigramEncryptedChats.shareLifetime + 1)
        let text = LumigramEncryptedChats.Outgoing(text: "hi", hasMedia: false, fileName: nil, mimeType: nil)
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([text], account: self.account, peerId: 9))
    }
}

/// M3: message ids from different id spaces (a supergroup and a private chat) don't order key messages.
final class IdSpaceTests: XCTestCase {
    func testARotationSeenFirstInASupergroupIsNotEarlier() {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "OLD", publicKey: "pub-OLD", messageId: 500_000, space: 0, autoAccept: true)
        let group = LumigramEncryptionRules.idSpace(chat: -1001, isSupergroup: true)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "pub-NEW", messageId: 3_100, space: group, vouchedByCurrent: true, autoAccept: true), .current(verified: false))
        XCTAssertEqual(entry.key?.fingerprint, "NEW")
    }

    func testAKeyFromABusySupergroupDoesNotBlockTheChat() {
        var entry = LumigramPeerKey()
        let group = LumigramEncryptionRules.idSpace(chat: -1001, isSupergroup: true)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 9_000_000, space: group, autoAccept: true)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "pub-B", messageId: 40, space: 0, autoAccept: true), .switched)
        XCTAssertEqual(entry.key?.fingerprint, "B")
    }

    func testInsideOneSpaceOlderIsStillEarlier() {
        var entry = LumigramPeerKey()
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "pub-B", messageId: 60, space: 0, autoAccept: true)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10, space: 0, autoAccept: true), .earlier)
        XCTAssertEqual(LumigramEncryptionRules.idSpace(chat: 42, isSupergroup: false), 0)
    }
}

/// M4: who can read a group is compared with the last send even after a restart (it lives in the group's entry).
final class GroupReaderTests: XCTestCase {
    func testChangesSurviveARestart() throws {
        var group = LumigramPeerKey()
        var changes = LumigramEncryptionRules.readerChanges(&group, reading: [1, 2], leftOut: [3])
        XCTAssertEqual(changes.sharedKey, [1, 2], "the first send says who reads it")
        XCTAssertEqual(changes.cantRead, [])
        // The app is closed; the server adds member 4 with a key and member 5 without one.
        group = try JSONDecoder().decode(LumigramPeerKey.self, from: JSONEncoder().encode(group))
        changes = LumigramEncryptionRules.readerChanges(&group, reading: [1, 2, 4], leftOut: [3, 5])
        XCTAssertEqual(changes.sharedKey, [4])
        XCTAssertEqual(changes.cantRead, [5])
        changes = LumigramEncryptionRules.readerChanges(&group, reading: [1, 2, 4], leftOut: [3, 5])
        XCTAssertEqual(changes.sharedKey, [])
        XCTAssertEqual(changes.cantRead, [])
    }
}

/// L1: only real encrypted containers pass as OpenPGP; a name or MIME type isn't enough.
final class ContainerTests: XCTestCase {
    func testContentDecides() {
        XCTAssertTrue(LumigramArmor.isEncryptedContainer(Data("-----BEGIN PGP MESSAGE-----\n\nwcBM".utf8)))
        XCTAssertTrue(LumigramArmor.isEncryptedContainer(Data([0xC1, 0x0C])), "new-format session key packet")
        XCTAssertTrue(LumigramArmor.isEncryptedContainer(Data([0xD2, 0x0C])), "new-format encrypted data")
        XCTAssertTrue(LumigramArmor.isEncryptedContainer(Data([0x84, 0x5E])), "old-format session key packet")
        XCTAssertFalse(LumigramArmor.isEncryptedContainer(Data("= My notes\nplain AsciiDoc".utf8)))
        XCTAssertFalse(LumigramArmor.isEncryptedContainer(Data("-----BEGIN PGP SIGNED MESSAGE-----\n".utf8)))
        XCTAssertFalse(LumigramArmor.isEncryptedContainer(Data([0x89, 0x01])), "a signature packet")
        XCTAssertFalse(LumigramArmor.isEncryptedContainer(Data()))
    }

    func testTheGuardTrustsOnlyLumigramsOwnFile() {
        let account: Int64 = 7_100_003
        LumigramEncryptedChats.set([9], account: account)
        defer { LumigramEncryptedChats.set([], account: account) }
        let ours = LumigramEncryptedChats.Outgoing(text: "", hasMedia: true, fileName: "encrypted.pgp", mimeType: "application/pgp-encrypted")
        XCTAssertTrue(LumigramEncryptedChats.allowsOutgoing([ours], account: account, peerId: 9))
        let notes = LumigramEncryptedChats.Outgoing(text: "", hasMedia: true, fileName: "notes.asc", mimeType: "text/plain")
        XCTAssertFalse(LumigramEncryptedChats.allowsOutgoing([notes], account: account, peerId: 9), "checked by its content in LumigramEncryptedSend")
    }
}
