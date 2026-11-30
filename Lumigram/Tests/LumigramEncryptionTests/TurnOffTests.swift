import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

private func key(_ fingerprint: String, id: Int32? = nil) -> LumigramPeerKey.Key {
    return LumigramPeerKey.Key(fingerprint: fingerprint, publicKey: "pub-" + fingerprint, messageId: id)
}

/// Turning a chat off only stops encrypting what the user sends: their key stays theirs.
final class TurnOffTests: XCTestCase {
    /// Turned on, keys exchanged (their key message came in after ours), then turned off.
    private func exchangedThenOff(verified: Bool = false) -> LumigramPeerKey {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10, autoAccept: true), .inUse(verified: false))
        entry.verified = verified
        LumigramEncryptionRules.turnOff(&entry)
        return entry
    }

    func testIncomingSignedMessageAfterTurnOffIsTheirs() {
        let entry = self.exchangedThenOff()
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .off)
        XCTAssertEqual(LumigramEncryptionRules.signatureKeys(entry).map(\.publicKey), ["pub-A"])
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "A", strict: false), .theirs)
        XCTAssertNil(LumigramEncryptionRules.signerKey(entry, fingerprint: "STRANGER", strict: false))
    }

    func testTurnOffKeepsTrustAndVerified() {
        var entry = self.exchangedThenOff(verified: true)
        XCTAssertTrue(entry.verified)
        XCTAssertEqual(entry.key?.fingerprint, "A")
        XCTAssertEqual(entry.rejected, [])
        entry.strict = true
        XCTAssertTrue(LumigramEncryptionRules.isTrusted(entry))
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "A", strict: true), .theirs)
    }

    func testKeyBubbleReadsAsTheirKnownKeyWhileOff() {
        var entry = self.exchangedThenOff()
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10, autoAccept: true), .known(verified: false))
        entry.verified = true
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10, autoAccept: true), .known(verified: true))
    }

    func testKeyBubbleIsAnOfferOnlyBeforeAnyExchange() {
        var entry = LumigramPeerKey()
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10), .offered)
        entry.offeredOwnKey = "OWN"
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10), .known(verified: false))
    }

    func testTurningOnAgainIsOneTapAndSendsNothing() {
        var entry = self.exchangedThenOff()
        XCTAssertEqual(LumigramEncryptionRules.turnOnAction(entry, own: .usable, keySync: false), .sendKey)
        XCTAssertTrue(LumigramEncryptionRules.turnsOnWithoutSending(entry, ownVersion: "OWN"))
        XCTAssertFalse(LumigramEncryptionRules.turnsOnWithoutSending(entry, ownVersion: "OWN+pq"), "a new own key still goes out")
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        XCTAssertEqual(LumigramEncryptionRules.chatState(entry, own: .usable), .on)
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10), .inUse(verified: false))
    }

    func testTurnOffSurvivesStorage() throws {
        let entry = self.exchangedThenOff()
        let decoded = try JSONDecoder().decode(LumigramPeerKey.self, from: JSONEncoder().encode(entry))
        XCTAssertFalse(decoded.enabled, "sentOwnKey would turn it back on when read")
        XCTAssertEqual(decoded, entry)
    }

    func testOnlySendUnencryptedStillCountsAsExchanged() {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10)
        entry.sendUnencrypted = true
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10), .known(verified: false))
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "A", strict: false), .theirs)
        XCTAssertEqual(LumigramEncryptionRules.turnOnAction(entry, own: .usable, keySync: false), .sendKey)
    }

    func testForgetIsNotTurnOff() {
        var entry = self.exchangedThenOff()
        LumigramEncryptionRules.forget(&entry)
        XCTAssertNil(LumigramEncryptionRules.signerKey(entry, fingerprint: "A", strict: false))
        XCTAssertEqual(entry.rejected, ["A"])
    }

    func testSignerCases() {
        var entry = LumigramPeerKey()
        entry.key = key("A", id: 10)
        entry.retiredKeys = [key("OLD", id: 1)]
        entry.pending = key("NEW", id: 20)
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "OLD", strict: false), .theirs)
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "NEW", strict: false), .newKey)
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "A", strict: true), .notTrusted)
        entry.trusted = true
        XCTAssertEqual(LumigramEncryptionRules.signerKey(entry, fingerprint: "A", strict: true), .theirs)
    }
}

/// Key bubbles and lock marks are drawn again when that person's key state changes.
final class RedrawTests: XCTestCase {
    func testStateChangesRedrawAndRepeatsDont() {
        var entry = LumigramPeerKey()
        LumigramEncryptionRules.turnOn(&entry, ownFingerprint: "OWN", strict: false)
        _ = LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10)
        let changes: [(String, (inout LumigramPeerKey) -> Void)] = [
            ("turn off", { LumigramEncryptionRules.turnOff(&$0) }),
            ("forget", { LumigramEncryptionRules.forget(&$0) }),
            ("trust", { $0.trusted = true }),
            ("verify", { $0.verified = true }),
            ("strict", { $0.strict = true }),
            ("new key", { _ = LumigramEncryptionRules.receiveKey(&$0, fingerprint: "B", publicKey: "pub-B", messageId: 20, autoAccept: true) }),
        ]
        for (name, change) in changes {
            var after = entry
            change(&after)
            XCTAssertTrue(LumigramEncryptionRules.changesShownMessages(entry, after), name)
        }
        var again = entry
        _ = LumigramEncryptionRules.receiveKey(&again, fingerprint: "A", publicKey: "pub-A2", messageId: 30)
        XCTAssertEqual(again.key?.messageId, 30)
        XCTAssertFalse(LumigramEncryptionRules.changesShownMessages(entry, again), "a newer copy of the same key")
    }

    func testStoreReportsChangesOnce() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumigram-redraw-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "lumigram-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
            LumigramEncryptionStore.changed = nil
            LumigramEncryptedChats.set([], account: 7_000_002)
        }
        let store = LumigramEncryptionStore(account: 7_000_002, url: directory.appendingPathComponent("7000002.json"), retiredSwitch: LumigramRetiredSwitch(defaults: defaults))
        var reported: [Int64] = []
        LumigramEncryptionStore.changed = { account, peer in
            XCTAssertEqual(account, 7_000_002)
            reported.append(peer)
            // Reading the store from the callback must not deadlock.
            _ = store.peer(peer)
        }
        store.update(5) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN", strict: false) }
        store.update(5) { _ = LumigramEncryptionRules.receiveKey(&$0, fingerprint: "A", publicKey: "pub-A", messageId: 1) }
        store.update(5) { _ = LumigramEncryptionRules.receiveKey(&$0, fingerprint: "A", publicKey: "pub-A", messageId: 1) }
        store.update(5) { LumigramEncryptionRules.turnOff(&$0) }
        XCTAssertEqual(reported, [5, 5, 5])
    }

    func testShownMessagesForAPersonAndTheirGroups() {
        let shown = LumigramShownMessages()
        shown.note(account: 1, chat: 5, id: 10, author: 5)
        shown.note(account: 1, chat: 5, id: 11, author: 1)
        shown.note(account: 1, chat: -100, id: 7, author: 5)
        shown.note(account: 1, chat: -100, id: 8, author: 6)
        XCTAssertEqual(shown.affected(account: 1, peer: 5), [5: [10, 11], -100: [7]])
        XCTAssertEqual(shown.affected(account: 1, peer: -100), [-100: [7, 8]])
        XCTAssertEqual(shown.affected(account: 2, peer: 5), [:])
        for id in 0 ..< Int32(LumigramShownMessages.perChat + 50) {
            shown.note(account: 1, chat: 9, id: id, author: 9)
        }
        let kept = shown.affected(account: 1, peer: 9)[9] ?? []
        XCTAssertEqual(kept.count, LumigramShownMessages.perChat)
        XCTAssertEqual(kept.first, 50, "the oldest go first")
        shown.removeAccount(1)
        XCTAssertEqual(shown.affected(account: 1, peer: 5), [:])
    }
}
