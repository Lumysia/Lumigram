import XCTest
@testable import LumigramCore
import LumigramText

final class ChatOptionsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var settings: LumigramSettings!

    override func setUp() {
        let suite = "lumigram.tests.chatOptions.\(UUID().uuidString)"
        self.defaults = UserDefaults(suiteName: suite)
        self.settings = LumigramSettings(defaults: self.defaults)
    }

    func testOptionsArePerAccountAndChat() {
        XCTAssertFalse(self.settings.isOn(.invisibleInk, account: 1, chat: 10))
        self.settings.set(.invisibleInk, account: 1, chat: 10, on: true)
        XCTAssertTrue(self.settings.isOn(.invisibleInk, account: 1, chat: 10))
        XCTAssertFalse(self.settings.isOn(.invisibleInk, account: 2, chat: 10))
        XCTAssertFalse(self.settings.isOn(.invisibleInk, account: 1, chat: 100))
        XCTAssertFalse(self.settings.isOn(.hidePreviews, account: 1, chat: 10))
        // A negative chat id (a group) is its own entry too.
        self.settings.set(.hidePreviews, account: 1, chat: -10, on: true)
        XCTAssertTrue(self.settings.isOn(.hidePreviews, account: 1, chat: -10))
        XCTAssertFalse(self.settings.isOn(.hidePreviews, account: 1, chat: 10))
    }

    func testTurningOnTwiceKeepsOneEntryAndOffRemovesIt() {
        self.settings.set(.hidePreviews, account: 1, chat: 10, on: true)
        self.settings.set(.hidePreviews, account: 1, chat: 10, on: true)
        XCTAssertEqual(self.settings[.hiddenPreviewChats], ["1:10"])
        self.settings.set(.hidePreviews, account: 1, chat: 10, on: false)
        XCTAssertEqual(self.settings[.hiddenPreviewChats], [])
        XCTAssertFalse(self.settings.isOn(.hidePreviews, account: 1, chat: 10))
    }

    func testChatListPreviewOfAHiddenChat() {
        let shared = LumigramSettings.shared
        shared.set(.hidePreviews, account: 99, chat: 77, on: true)
        defer { shared.set(.hidePreviews, account: 99, chat: 77, on: false) }
        XCTAssertEqual(lumigramChatListPreview("secret plans", languageCode: "en", account: 99, chat: 77, unread: true, isMessageRow: false), "New message")
        XCTAssertEqual(lumigramChatListPreview("secret plans", languageCode: "zh", account: 99, chat: 77, unread: true, isMessageRow: false), "新消息")
        XCTAssertEqual(lumigramChatListPreview("secret plans", languageCode: "en", account: 99, chat: 77, unread: false, isMessageRow: false), "")
        // A search result is the message the user looked for.
        XCTAssertEqual(lumigramChatListPreview("secret plans", languageCode: "en", account: 99, chat: 77, unread: true, isMessageRow: true), "secret plans")
        XCTAssertEqual(lumigramChatListPreview("secret plans", languageCode: "en", account: 99, chat: 78, unread: true, isMessageRow: false), "secret plans")
        XCTAssertTrue(lumigramHidesPreview(account: 99, chat: 77))
        XCTAssertFalse(lumigramInvisibleInk(account: 99, chat: 77))
    }

    func testChatListsSyncEndToEndEncrypted() {
        XCTAssertEqual(LumigramSettings.sync[LumigramSettings.Keys.invisibleInkChats.name], .keychain)
        XCTAssertEqual(LumigramSettings.sync[LumigramSettings.Keys.hiddenPreviewChats.name], .keychain)
    }

    func testNewMessageText() {
        XCTAssertEqual(LumigramStrings(languageCode: "en-CA")[.newMessage], "New message")
        XCTAssertEqual(LumigramStrings(languageCode: "zh-Hans-CN")[.newMessage], "新消息")
    }
}
