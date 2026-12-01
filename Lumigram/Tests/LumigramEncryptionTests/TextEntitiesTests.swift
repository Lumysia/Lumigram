import Foundation
import XCTest
@testable import LumigramEncryptionRules

/// Formatting rides with an encrypted message; what arrives is the sender's word, so only what fits the text is used.
final class TextEntitiesTests: XCTestCase {
    private func roundTrip(_ entities: [LumigramTextEntity], _ text: String) -> [LumigramTextEntity] {
        guard let value = LumigramTextEntity.encode(entities, text: text) else {
            return []
        }
        return LumigramTextEntity.decode(value, text: text)
    }

    func testEveryKindRoundTrips() {
        let text = String(repeating: "x", count: 40)
        let entities: [LumigramTextEntity] = [
            .init(range: 0 ..< 2, kind: .bold),
            .init(range: 1 ..< 3, kind: .italic),
            .init(range: 2 ..< 4, kind: .underline),
            .init(range: 3 ..< 5, kind: .strikethrough),
            .init(range: 4 ..< 6, kind: .spoiler),
            .init(range: 5 ..< 7, kind: .code),
            .init(range: 6 ..< 8, kind: .pre(language: "swift")),
            .init(range: 7 ..< 9, kind: .pre(language: nil)),
            .init(range: 8 ..< 10, kind: .textUrl("https://example.org/a?b=c&d=\"é\"")),
            .init(range: 9 ..< 11, kind: .textMention(userId: 777_000)),
            .init(range: 10 ..< 12, kind: .blockQuote(collapsed: false)),
            .init(range: 11 ..< 13, kind: .blockQuote(collapsed: true)),
            .init(range: 12 ..< 14, kind: .customEmoji(fileId: 5_368_324_170_671_202_286)),
            .init(range: 13 ..< 15, kind: .customEmoji(fileId: -1)),
            .init(range: 14 ..< 16, kind: .date(timestamp: 1_764_547_200, format: 9)),
            .init(range: 15 ..< 17, kind: .date(timestamp: 1_764_547_200, format: nil)),
        ]
        XCTAssertEqual(self.roundTrip(entities, text), entities)
    }

    func testCustomEmojiIdsStayExactAsStrings() throws {
        let value = try XCTUnwrap(LumigramTextEntity.encode([.init(range: 0 ..< 2, kind: .customEmoji(fileId: Int64.max))], text: "😭喵喵"))
        XCTAssertEqual(value, #"[["e",0,2,"9223372036854775807"]]"#)
    }

    /// Telegram counts UTF-16 code units: an emoji outside the BMP is two, a CJK character one, a flag four.
    func testRangesCountUTF16() {
        let text = "😭喵喵🇨🇦"
        XCTAssertEqual(text.utf16.count, 8)
        let entities: [LumigramTextEntity] = [
            .init(range: 0 ..< 2, kind: .customEmoji(fileId: 42)),
            .init(range: 2 ..< 4, kind: .bold),
            .init(range: 4 ..< 8, kind: .customEmoji(fileId: 43)),
        ]
        XCTAssertEqual(self.roundTrip(entities, text), entities)
        XCTAssertEqual(self.roundTrip([.init(range: 4 ..< 9, kind: .bold)], text), [])
    }

    func testNothingToCarryIsNil() {
        XCTAssertNil(LumigramTextEntity.encode([], text: "hi"))
        XCTAssertNil(LumigramTextEntity.encode([.init(range: 0 ..< 5, kind: .bold)], text: "hi"))
    }

    func testOutOfRangeAndMalformedEntriesAreSkipped() {
        let text = "hello"
        let value = """
        [["b",0,5],["b",-1,2],["b",3,3],["b",5,1],["b",0,0],["b",0,-2],["i",9223372036854775807,9223372036854775807],
         ["b",1.5,2],["b","0",2],["b",0],[],"b",{"b":1},null,["zz",0,1],["u",1,2,"extra",{}],
         ["a",0,1],["a",0,1,""],["a",0,1,42],["m",0,1,"0"],["m",0,1,"-5"],["m",0,1,"4503599627370497"],["m",0,1,12],
         ["e",0,1,"0"],["e",0,1,"x"],["e",0,1,"99999999999999999999"],["d",0,1],["d",0,1,0],["d",0,1,99999999999],
         ["pre",0,1,"\(String(repeating: "x", count: 65))"],["s",2,3]]
        """
        XCTAssertEqual(LumigramTextEntity.decode(value, text: text), [
            .init(range: 0 ..< 5, kind: .bold),
            .init(range: 1 ..< 3, kind: .underline),
            .init(range: 2 ..< 5, kind: .strikethrough),
        ])
    }

    func testCustomEmojiCannotHideText() {
        let text = String(repeating: "a", count: 100)
        XCTAssertEqual(LumigramTextEntity.decode(#"[["e",0,100,"5"]]"#, text: text), [])
        XCTAssertEqual(LumigramTextEntity.decode(#"[["e",0,15,"5"]]"#, text: text), [.init(range: 0 ..< 15, kind: .customEmoji(fileId: 5))])
    }

    func testGarbageAndOversizedValuesGiveNothing() {
        for value in ["", "{}", "[", "null", "\"b\"", "[[[[[[[[[[]]]]]]]]]]", String(repeating: "[", count: 10_000)] {
            XCTAssertEqual(LumigramTextEntity.decode(value, text: "hello"), [], value.prefix(20) + "")
        }
        let many = "[" + Array(repeating: #"["b",0,1]"#, count: 2000).joined(separator: ",") + "]"
        XCTAssertGreaterThan(many.utf8.count, LumigramTextEntity.maxEncoded)
        XCTAssertEqual(LumigramTextEntity.decode(many, text: "hello"), [])
    }

    func testEncodingStopsAtTheSizeCap() throws {
        let text = String(repeating: "x", count: 5000)
        let entities = (0 ..< 5000).map { LumigramTextEntity(range: $0 ..< $0 + 1, kind: .bold) }
        let value = try XCTUnwrap(LumigramTextEntity.encode(entities, text: text))
        XCTAssertLessThanOrEqual(value.utf8.count, LumigramTextEntity.maxEncoded)
        let decoded = LumigramTextEntity.decode(value, text: text)
        XCTAssertGreaterThan(decoded.count, 1000)
        XCTAssertEqual(decoded, Array(entities.prefix(decoded.count)))
    }

    func testRandomValuesNeverTrap() {
        var generator = SystemRandomNumberGenerator()
        let pieces = ["[", "]", ",", "\"b\"", "\"e\"", "\"a\"", "\"d\"", "0", "1", "-1", "2", "1e9", "\"5\"", "null", "true", "{}", "\"q\""]
        for _ in 0 ..< 5000 {
            let value = (0 ..< Int.random(in: 1 ... 30, using: &generator)).map { _ in pieces.randomElement(using: &generator)! }.joined()
            for entity in LumigramTextEntity.decode(value, text: "ab😭") {
                XCTAssertTrue(entity.range.lowerBound >= 0 && entity.range.upperBound <= 4 && !entity.range.isEmpty, value)
            }
        }
    }
}
