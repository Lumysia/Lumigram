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
