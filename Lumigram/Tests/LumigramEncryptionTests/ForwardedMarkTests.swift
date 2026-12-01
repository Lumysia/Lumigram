import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

/// A forwarded message that decrypted is checked against the author its forward header names.
final class ForwardedMarkTests: XCTestCase {
    /// As the chat decides it: the author's keys, and which of them made a valid signature.
    private func showsLock(author entry: LumigramPeerKey, signedBy fingerprint: String?) -> Bool {
        let known = !LumigramEncryptionRules.signatureKeys(entry).isEmpty
        let signer = fingerprint.flatMap { LumigramEncryptionRules.signerKey(entry, fingerprint: $0, strict: false) }
        return LumigramEncryptionRules.forwardShowsLock(authorKeyKnown: known, signer: signer)
    }

    private func authorWithKey() -> LumigramPeerKey {
        var entry = LumigramPeerKey()
        XCTAssertEqual(LumigramEncryptionRules.receiveKey(&entry, fingerprint: "A", publicKey: "pub-A", messageId: 10, autoAccept: true), .current(verified: false))
        return entry
    }

    func testSignedByTheNamedAuthorShowsTheLock() {
        XCTAssertTrue(self.showsLock(author: self.authorWithKey(), signedBy: "A"))
    }

    func testSignedBySomeoneElseOrNotAtAllShowsTheWarning() {
        let entry = self.authorWithKey()
        XCTAssertFalse(self.showsLock(author: entry, signedBy: "STRANGER"))
        XCTAssertFalse(self.showsLock(author: entry, signedBy: nil))
    }

    func testAnEarlierKeyOfTheAuthorStillCounts() {
        var entry = self.authorWithKey()
        entry.retiredKeys = [LumigramPeerKey.Key(fingerprint: "OLD", publicKey: "pub-OLD", messageId: 2)]
        XCTAssertTrue(self.showsLock(author: entry, signedBy: "OLD"))
    }

    func testAKeyWaitingForTheUserDoesNotCount() {
        var entry = self.authorWithKey()
        entry.pending = LumigramPeerKey.Key(fingerprint: "NEW", publicKey: "pub-NEW", messageId: 20)
        XCTAssertFalse(self.showsLock(author: entry, signedBy: "NEW"))
    }

    /// Strict mode is the chat's, not the forward's: an author not trusted there still signed it.
    func testStrictModeOfTheirChatDoesNotTurnItIntoAWarning() {
        var entry = self.authorWithKey()
        entry.strict = true
        XCTAssertTrue(self.showsLock(author: entry, signedBy: "A"))
    }

    /// A forward that hides its author, or names someone whose key isn't known: nothing to check against.
    func testAnAuthorWithoutAKeyShowsTheLockForTheEncryptionAlone() {
        XCTAssertTrue(self.showsLock(author: LumigramPeerKey(), signedBy: nil))
        XCTAssertTrue(LumigramEncryptionRules.forwardShowsLock(authorKeyKnown: false, signer: nil))
    }

    /// Each origin decrypts and is remembered on its own: a forward is checked against another author.
    func testOriginsAreDistinct() {
        XCTAssertNotEqual(LumigramEncryption.Origin.author, .forwarded(from: nil))
        XCTAssertNotEqual(LumigramEncryption.Origin.forwarded(from: 1), .forwarded(from: nil))
    }
}
