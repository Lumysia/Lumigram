import XCTest
@testable import LumigramCore
import LumigramText

/// What previews (the chat list, notifications) say for what can't be shown decrypted: plain words, no emoji.
final class PreviewTextTests: XCTestCase {
    private let armored = "-----BEGIN PGP MESSAGE-----\n\nwcBMA\n-----END PGP MESSAGE-----"
    private let key = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nxjMEZ\n-----END PGP PUBLIC KEY BLOCK-----"

    func testEncryptedTextFilesAndKeysAreNamed() {
        let english = LumigramStrings(languageCode: "en")
        XCTAssertEqual(english.named(self.armored), "Encrypted message")
        XCTAssertEqual(english.named(LumigramEncryption.mediaFileName), "Encrypted message")
        XCTAssertEqual(english.named("🔑 My OpenPGP key\n\n" + self.key), "Encryption key")
        XCTAssertNil(english.named("see you at 5"))
        let chinese = LumigramStrings(languageCode: "zh-Hans")
        XCTAssertEqual(chinese.named(self.armored), "加密消息")
        XCTAssertEqual(chinese.named(self.key), "加密密钥")
    }

    /// A notification's body from Telegram's server puts the sender's name before the text in groups.
    func testANotificationBodyWithAPrefixIsNamedToo() {
        XCTAssertEqual(LumigramStrings(languageCode: "en").named("Ann: " + self.armored), "Encrypted message")
    }

    func testChatListFallbackHasNoEmoji() {
        let preview = lumigramChatListPreview(self.armored, languageCode: "en", account: 1, chat: 2, unread: true, isMessageRow: false)
        XCTAssertEqual(preview, "Encrypted message")
        XCTAssertEqual(lumigramChatListPreview(self.key, languageCode: "zh", account: 1, chat: 2, unread: false, isMessageRow: false), "加密密钥")
        XCTAssertEqual(lumigramChatListPreview("hello", languageCode: "en", account: 1, chat: 2, unread: false, isMessageRow: false), "hello")
    }

    /// Telegram's chat list calls LumigramHooks, which reaches this once LumigramCore registered.
    func testTheChatListReachesTheRegisteredPreview() {
        lumigramRegisterCore()
        XCTAssertEqual(LumigramImplementation.chatListPreview(self.armored, "en", 1, 2, true, false), "Encrypted message")
    }

    func testHiddenPreviewsStillWinOverEncryptedText() {
        LumigramSettings.shared.set(.hidePreviews, account: 1, chat: 3, on: true)
        defer { LumigramSettings.shared.set(.hidePreviews, account: 1, chat: 3, on: false) }
        XCTAssertEqual(lumigramChatListPreview(self.armored, languageCode: "en", account: 1, chat: 3, unread: true, isMessageRow: false), "New message")
        XCTAssertEqual(lumigramChatListPreview(self.armored, languageCode: "en", account: 1, chat: 3, unread: false, isMessageRow: false), "")
    }

    /// File lists and the attachment menu's recent files go through what LumigramUI registers, and stay as Telegram
    /// gives them where it registered nothing (extensions, before launch finishes).
    func testFileListsGoThroughTheRegisteredMapping() {
        let context = NSObject()
        XCTAssertEqual(lumigramListedMessage("encrypted.pgp", context: context), "encrypted.pgp")
        XCTAssertEqual(lumigramResendable(["encrypted.pgp", "notes.pdf"]), ["encrypted.pgp", "notes.pdf"])
        LumigramEncryption.listed = { message, _ in (message as? String) == LumigramEncryption.mediaFileName ? LumigramStrings(languageCode: "en")[.encryptedFile] : message }
        LumigramEncryption.resendable = { messages in messages.filter { ($0 as? String) != LumigramEncryption.mediaFileName } }
        defer {
            LumigramEncryption.listed = nil
            LumigramEncryption.resendable = nil
        }
        XCTAssertEqual(lumigramListedMessage("encrypted.pgp", context: context), "Encrypted file")
        XCTAssertEqual(lumigramListedMessage("notes.pdf", context: context), "notes.pdf")
        XCTAssertEqual(lumigramResendable(["encrypted.pgp", "notes.pdf"]), ["notes.pdf"])
        XCTAssertEqual(LumigramStrings(languageCode: "zh-Hans")[.encryptedFile], "加密文件")
    }

    func testMediaIsNamedInTelegramsWords() {
        let english = LumigramStrings(languageCode: "en")
        XCTAssertEqual(english.media("photo"), "Photo")
        XCTAssertEqual(english.media("round"), "Video Message")
        XCTAssertEqual(english.media("voice"), "Voice Message")
        XCTAssertEqual(english.media("sticker", emoji: "😀"), "Sticker 😀")
        XCTAssertEqual(english.media("sticker", emoji: ""), "Sticker")
        XCTAssertEqual(english.media("something new"), "File")
        XCTAssertEqual(LumigramStrings(languageCode: "zh").media("photo"), "图片")
    }
}
