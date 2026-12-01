import XCTest
@testable import LumigramEncryptionRules

/// Every screen opens a message's media as the chat shows it, never as the encrypted file Lumigram made.
final class OpeningTests: XCTestCase {
    private let listedName = "Encrypted file"

    private func opening(shownDecrypted: Bool = false, name: String? = "encrypted.pgp", mimeType: String = "application/pgp-encrypted", encrypted: Bool = true, encryptableChat: Bool = true) -> LumigramEncryptionRules.Opening {
        return LumigramEncryptionRules.opening(shownDecrypted: shownDecrypted, encryptedFile: encrypted ? (name: name, mimeType: mimeType) : nil, listedName: self.listedName, encryptableChat: encryptableChat)
    }

    func testDecryptedMediaOpensAsTheChatShowsIt() {
        XCTAssertEqual(self.opening(shownDecrypted: true, encrypted: false), .shown)
        XCTAssertEqual(self.opening(shownDecrypted: true, encryptableChat: false), .shown)
    }

    func testOurFileNotDecryptedYetIsDecryptedFirst() {
        XCTAssertEqual(self.opening(), .decryptFirst)
    }

    func testAListsNameForOurFileIsStillOurFile() {
        XCTAssertEqual(self.opening(name: "Encrypted file"), .decryptFirst)
        XCTAssertEqual(self.opening(name: "Encrypted file", mimeType: "application/octet-stream"), .asIs)
    }

    func testSomeoneElsesOpenPGPFileOpensAsTheFileItIs() {
        XCTAssertEqual(self.opening(name: "report.pdf.gpg"), .asIs)
        XCTAssertEqual(self.opening(name: "key.asc", mimeType: "application/pgp-keys"), .asIs)
    }

    func testOutsideAChatThatCanEncryptNothingIsDecrypted() {
        XCTAssertEqual(self.opening(encryptableChat: false), .asIs)
    }

    func testOrdinaryMediaIsLeftToTelegram() {
        XCTAssertEqual(self.opening(encrypted: false), .asIs)
    }
}
