import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

private func key(_ fingerprint: String, id: Int32? = nil) -> LumigramPeerKey.Key {
    return LumigramPeerKey.Key(fingerprint: fingerprint, publicKey: "pub-" + fingerprint, messageId: id)
}

/// A new key the current one vouched for (another device of theirs, a key they imported) takes over quietly.
final class KeyTransitionTests: XCTestCase {
    private func encrypted(with current: LumigramPeerKey.Key) -> LumigramPeerKey {
        var entry = LumigramPeerKey()
        entry.key = current
        entry.enabled = true
        entry.verified = true
        return entry
    }

    func testVouchedKeyTakesOverAndKeepsTheOldOneForOldMessages() {
        var entry = self.encrypted(with: key("OLD", id: 10))
        let bubble = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "pub-NEW", messageId: 20, vouchedByCurrent: true)
        XCTAssertEqual(bubble, .inUse(verified: true))
        XCTAssertEqual(entry.key?.fingerprint, "NEW")
        XCTAssertNil(entry.pending)
        XCTAssertEqual(entry.retired, ["OLD"])
        XCTAssertEqual(entry.retiredKeys.map(\.fingerprint), ["OLD"])
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
    }

    func testUnvouchedKeyStillWaitsForTheUser() {
        var entry = self.encrypted(with: key("OLD", id: 10))
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "pub-NEW", messageId: 20), .changed)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .paused)
    }

    func testVouchingNeverOverridesARejectedKeyOrHistory() {
        var entry = self.encrypted(with: key("OLD", id: 10))
        entry.rejected = ["BAD"]
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "BAD", publicKey: "pub-BAD", messageId: 20, vouchedByCurrent: true), .rejected)
        XCTAssertEqual(entry.key?.fingerprint, "OLD")
        // An older message than the key in use is history, vouched or not.
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "pub-NEW", messageId: 5, vouchedByCurrent: true), .earlier)
        XCTAssertEqual(entry.key?.fingerprint, "OLD")
    }

    func testUsingANewKeyByHandKeepsTheOldOneToo() {
        var entry = self.encrypted(with: key("OLD", id: 10))
        let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "NEW", publicKey: "pub-NEW", messageId: 20)
        LumigramEncryptionRules.useNewKey(&entry)
        XCTAssertEqual(entry.retiredKeys.map(\.publicKey), ["pub-OLD"])
        XCTAssertFalse(entry.verified)
    }

    func testEntriesFromEarlierVersionsDecode() throws {
        let json = #"{"key":{"fingerprint":"A","publicKey":"p"},"retired":["B"],"enabled":true}"#
        let entry = try JSONDecoder().decode(LumigramPeerKey.self, from: Data(json.utf8))
        XCTAssertEqual(entry.retiredKeys, [])
        XCTAssertFalse(entry.isGroup)
        XCTAssertEqual(entry.retired, ["B"])
    }
}

final class GroupRulesTests: XCTestCase {
    private func member(_ fingerprint: String?, pending: Bool = false) -> LumigramPeerKey {
        var entry = LumigramPeerKey()
        entry.key = fingerprint.map { key($0) }
        if pending {
            entry.pending = key("P")
        }
        return entry
    }

    private var group: LumigramPeerKey {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOnGroup(&entry, ownFingerprint: "ME")
        return entry
    }

    /// Members without a key are left out, never block the others; only nobody to encrypt to stops sending.
    func testMembersWithoutKeysAreLeftOut() {
        let group = self.group
        XCTAssertEqual(LumigramEncryptionRules.groupState(group, members: [self.member("A"), self.member("B")], own: .usable), .on)
        XCTAssertEqual(LumigramEncryptionRules.groupState(group, members: [self.member("A"), self.member(nil)], own: .usable), .on)
        XCTAssertFalse(LumigramEncryptionRules.receivesGroupMessages(self.member(nil), group: group))
        XCTAssertEqual(LumigramEncryptionRules.groupState(group, members: [self.member(nil), self.member(nil)], own: .usable), .missingKeys)
        // A key waiting for the user (an older version's pending change) leaves only that person out.
        XCTAssertFalse(LumigramEncryptionRules.receivesGroupMessages(self.member("A", pending: true), group: group))
        XCTAssertEqual(LumigramEncryptionRules.groupState(group, members: [self.member("A", pending: true), self.member("B")], own: .usable), .on)
    }

    /// Strict mode: only trusted (or verified) keys get the group's messages; the others are listed, not blocking.
    func testStrictGroupsSendOnlyToTrustedKeys() {
        var group = LumigramPeerKey()
        LumigramEncryptionRules.turnOnGroup(&group, ownFingerprint: "ME", strict: true)
        XCTAssertTrue(group.strict)
        var trusted = self.member("A")
        LumigramEncryptionRules.trust(&trusted)
        var verified = self.member("B")
        verified.verified = true
        let stranger = self.member("C")
        XCTAssertTrue(LumigramEncryptionRules.receivesGroupMessages(trusted, group: group))
        XCTAssertTrue(LumigramEncryptionRules.receivesGroupMessages(verified, group: group))
        XCTAssertFalse(LumigramEncryptionRules.receivesGroupMessages(stranger, group: group))
        XCTAssertEqual(LumigramEncryptionRules.groupState(group, members: [stranger], own: .usable), .missingKeys)
        XCTAssertEqual(LumigramEncryptionRules.groupState(group, members: [stranger, trusted], own: .usable), .on)
    }

    func testUnknownMembersBigGroupsAndMissingOwnKeyFailClosed() {
        XCTAssertEqual(LumigramEncryptionRules.groupState(self.group, members: nil, own: .usable), .unavailable)
        let many = Array(repeating: self.member("A"), count: LumigramEncryptionRules.maxGroupMembers + 1)
        XCTAssertEqual(LumigramEncryptionRules.groupState(self.group, members: many, own: .usable), .unavailable)
        XCTAssertEqual(LumigramEncryptionRules.groupState(self.group, members: [self.member("A")], own: .expired), .unavailable)
    }

    func testAGroupIsEncryptedForTheGuardOnceTurnedOn() {
        XCTAssertTrue(LumigramEncryptionRules.isEncrypted(self.group))
        XCTAssertFalse(LumigramEncryptionRules.isEncrypted(LumigramPeerKey()))
        var off = self.group
        LumigramEncryptionRules.forget(&off)
        XCTAssertFalse(LumigramEncryptionRules.isEncrypted(off))
        XCTAssertEqual(LumigramEncryptionRules.groupState(off, members: [self.member("A")], own: .usable), .off)
    }

    func testOnlyAMembersOwnMessageBringsTheirKey() {
        XCTAssertTrue(LumigramEncryptionRules.bringsMemberKey(incoming: true, author: 5, chat: -100, trustedSender: true))
        XCTAssertFalse(LumigramEncryptionRules.bringsMemberKey(incoming: true, author: 5, chat: -100, trustedSender: false))
        XCTAssertFalse(LumigramEncryptionRules.bringsMemberKey(incoming: false, author: 5, chat: -100, trustedSender: true))
        XCTAssertFalse(LumigramEncryptionRules.bringsMemberKey(incoming: true, author: nil, chat: -100, trustedSender: true))
        XCTAssertFalse(LumigramEncryptionRules.bringsMemberKey(incoming: true, author: -100, chat: -100, trustedSender: true))
    }
}

/// What counts as OpenPGP already, and what is plain text with some OpenPGP in it.
final class ArmorTests: XCTestCase {
    private let message = "-----BEGIN PGP MESSAGE-----\n\nwcBMA\n-----END PGP MESSAGE-----\n"
    private let key = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nmDMEZ\n-----END PGP PUBLIC KEY BLOCK-----"
    private let signed = "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\nhi\n-----BEGIN PGP SIGNATURE-----\n\niHUE\n-----END PGP SIGNATURE-----\n"

    func testBlocks() {
        XCTAssertTrue(LumigramEncryption.isMessage("  " + self.message))
        XCTAssertFalse(LumigramEncryption.isMessage(self.message + "secret"))
        XCTAssertFalse(LumigramEncryption.isMessage(self.message + self.message))
        XCTAssertTrue(LumigramEncryption.isClearsigned(self.signed))
        XCTAssertFalse(LumigramEncryption.isClearsigned("x" + self.signed))
        XCTAssertTrue(LumigramEncryption.isMarkedKeyMessage("🔑 My key\nFingerprint: AB\n\n" + self.key))
        XCTAssertFalse(LumigramEncryption.isMarkedKeyMessage(self.key), "a bare key is pasted by hand")
        XCTAssertFalse(LumigramEncryption.isMarkedKeyMessage("Here is my key\n" + self.key))
        XCTAssertTrue(LumigramEncryption.isKeyMessage("Here is my key\n" + self.key), "still shown as a key, with an offer")
    }

    func testOpenPGPFiles() {
        XCTAssertTrue(LumigramArmor.isFile(name: "encrypted.pgp", mimeType: "application/pgp-encrypted"))
        XCTAssertTrue(LumigramArmor.isFile(name: "Report.PDF.GPG", mimeType: "application/octet-stream"))
        XCTAssertTrue(LumigramArmor.isFile(name: nil, mimeType: "application/pgp-encrypted"))
        XCTAssertFalse(LumigramArmor.isFile(name: "photo.jpg", mimeType: "image/jpeg"))
    }
}

/// Key changes Signal's way: the new key takes over and the chat says so; strict mode waits for Trust.
final class KeySwitchTests: XCTestCase {
    private func keyed(_ fingerprint: String) -> LumigramPeerKey {
        var entry = LumigramPeerKey()
        let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: fingerprint, publicKey: fingerprint.lowercased(), messageId: 1, autoAccept: true)
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN")
        return entry
    }

    func testANewKeyTakesOverAndCanBeUndone() {
        var entry = self.keyed("A")
        entry.verified = true
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "b", messageId: 2, autoAccept: true), .switched)
        XCTAssertEqual(entry.key?.fingerprint, "B")
        XCTAssertFalse(entry.verified, "a verified key that changed isn't verified any more")
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
        XCTAssertTrue(entry.retiredKeys.contains { $0.fingerprint == "A" }, "older messages still show as theirs")
        LumigramEncryptionRules.keepPreviousKey(&entry)
        XCTAssertEqual(entry.key?.fingerprint, "A")
        XCTAssertTrue(entry.rejected.contains("B"))
        // The rejected key never takes over again on its own.
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "b", messageId: 3, autoAccept: true), .rejected)
        XCTAssertEqual(entry.key?.fingerprint, "A")
    }

    func testStrictChatsWaitForTrust() {
        var entry = LumigramPeerKey()
        let _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "a", messageId: 1, autoAccept: true)
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: true)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .paused, "a first key waits for Trust")
        LumigramEncryptionRules.trust(&entry)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "B", publicKey: "b", messageId: 2, autoAccept: true), .switched)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .paused, "a changed key waits too")
        LumigramEncryptionRules.trust(&entry)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
        XCTAssertNil(entry.replaced, "trusted: no going back")
    }

    /// Send My Key: our key goes out without turning encryption on, and a later Turn On sends nothing again.
    func testOfferedKeyDoesNotTurnEncryptionOn() throws {
        var entry = LumigramPeerKey()
        entry.offeredOwnKey = "OWN+pq"
        let decoded = try JSONDecoder().decode(LumigramPeerKey.self, from: JSONEncoder().encode(entry))
        XCTAssertFalse(decoded.enabled)
        XCTAssertEqual(decoded.offeredOwnKey, "OWN+pq")
        XCTAssertEqual(LumigramEncryptionRules.chatState(decoded, own: .usable), .off)
    }
}
