import XCTest
@testable import LumigramEncryptionRules

/// Our own encrypted media keeps showing decrypted when sending swaps in the server's id and file.
final class SentCopyTests: XCTestCase {
    private func sentCopy(wasBeingSent: Bool = true, sameId: Bool = false, sizeThen: Int64? = 13_210, sizeNow: Int64? = 13_210, earlier: LumigramEncryptionRules.Decryption) -> LumigramEncryptionRules.SentCopy? {
        return LumigramEncryptionRules.sentCopy(wasBeingSent: wasBeingSent, sameId: sameId, sizeThen: sizeThen, sizeNow: sizeNow, earlier: earlier)
    }

    func testDecryptedWhileSendingIsTakenOver() {
        XCTAssertEqual(self.sentCopy(earlier: .done(copyKept: true)), .takeOver)
    }

    func testRunningDecryptionIsWaitedFor() {
        XCTAssertEqual(self.sentCopy(earlier: .working), .wait)
    }

    func testNothingToTakeOverDecryptsTheSentFileAtOnce() {
        XCTAssertEqual(self.sentCopy(earlier: .failed), .decrypt)
        XCTAssertEqual(self.sentCopy(earlier: .done(copyKept: false)), .decrypt)
    }

    func testNeverDecryptedFollowsTheUsualRules() {
        XCTAssertNil(self.sentCopy(earlier: .notStarted))
    }

    func testOnlyAMessageThatWasBeingSentAndGotANewId() {
        XCTAssertNil(self.sentCopy(wasBeingSent: false, earlier: .done(copyKept: true)), "a received message")
        XCTAssertNil(self.sentCopy(sameId: true, earlier: .done(copyKept: true)), "still being sent")
    }

    func testAnotherFileIsNeverTakenOver() {
        XCTAssertNil(self.sentCopy(sizeNow: 13_211, earlier: .done(copyKept: true)))
        XCTAssertNil(self.sentCopy(sizeThen: nil, earlier: .done(copyKept: true)))
        XCTAssertNil(self.sentCopy(sizeNow: nil, earlier: .working))
    }
}
