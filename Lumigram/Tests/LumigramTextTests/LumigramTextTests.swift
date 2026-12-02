import XCTest
@testable import LumigramText

final class LumigramTextTests: XCTestCase {
    func testEveryLanguageHasEveryTextWithEnglishPlaceholders() {
        for language in LumigramLanguage.allCases {
            let table = language.table
            for key in LumigramStrings.Key.allCases {
                guard let english = Table.en[key] else {
                    XCTFail("English lacks \(key)")
                    continue
                }
                guard let text = table[key] else {
                    XCTFail("\(language.rawValue) lacks \(key)")
                    continue
                }
                XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty, "\(language.rawValue) \(key) is empty")
                XCTAssertEqual(LumigramStrings.placeholders(in: text), LumigramStrings.placeholders(in: english), "\(language.rawValue) \(key): \(text)")
                XCTAssertEqual(text.filter { $0 == "{" }.count, text.filter { $0 == "}" }.count, "\(language.rawValue) \(key): \(text)")
            }
        }
    }

    func testLanguageCodes() {
        XCTAssertEqual(LumigramLanguage(code: "de"), .de)
        XCTAssertEqual(LumigramLanguage(code: "pt-br"), .ptBR)
        XCTAssertEqual(LumigramLanguage(code: "pt-PT"), .ptBR)
        XCTAssertEqual(LumigramLanguage(code: "zh-hans"), .zhHans)
        XCTAssertEqual(LumigramLanguage(code: "zh-Hans-CN"), .zhHans)
        XCTAssertEqual(LumigramLanguage(code: "zh-Hant-TW"), .zhHant)
        XCTAssertEqual(LumigramLanguage(code: "zh_TW"), .zhHant)
        XCTAssertEqual(LumigramLanguage(code: "zh"), .zhHans)
        XCTAssertEqual(LumigramLanguage(code: "classic-zh-hk"), .zhHant)
        XCTAssertEqual(LumigramLanguage(code: "de-formal"), .de)
        XCTAssertEqual(LumigramLanguage(code: "en-US"), .en)
        XCTAssertEqual(LumigramLanguage(code: "fil"), .fil)
        XCTAssertEqual(LumigramLanguage(code: "nn"), .nb)
        XCTAssertNil(LumigramLanguage(code: "pirate"))
        XCTAssertNil(LumigramLanguage(code: ""))
    }

    func testCustomPackFallsBackToItsBaseLanguage() {
        XCTAssertEqual(LumigramStrings(languageCodes: ["pirate", "fr"]).language, .fr)
        XCTAssertEqual(LumigramStrings(languageCodes: ["pirate"]).language, .en)
        XCTAssertEqual(LumigramStrings(languageCodes: ["uk-raw", "ru"]).language, .uk)
    }

    func testPlaceholdersAreFilledOnce() {
        let strings = LumigramStrings(language: .en)
        XCTAssertEqual(strings[.encryptedTo, ["names": "{names}"]], "Encrypted to {names}.")
        XCTAssertEqual(strings[.summarizingStep, ["step": "2", "steps": "3"]], "Summarizing… (2/3)")
        XCTAssertEqual(LumigramStrings(language: .zhHans)[.forwardToSaved, ["chat": "收藏夹"]], "转发到收藏夹")
    }

    func testRightToLeftTextsStartRightToLeft() {
        let arabic = LumigramStrings(language: .ar)
        XCTAssertTrue(arabic[.aiBusy].hasPrefix("\u{200F}Apple"))
        XCTAssertTrue(LumigramStrings(language: .fa)[.cantReadToast, ["names": "Anna"]].hasPrefix("\u{200F}Anna"))
        XCTAssertFalse(arabic[.chatsHeader].hasPrefix("\u{200F}"))
        XCTAssertFalse(LumigramStrings(language: .en)[.aiBusy].hasPrefix("\u{200F}"))
    }
}
