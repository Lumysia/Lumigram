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
}
