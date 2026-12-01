import XCTest
@testable import LumigramCore

final class OnDeviceAITests: XCTestCase {
    func testLineFoldsAndCuts() {
        XCTAssertEqual(LumigramOnDeviceAI.line(author: "Ann", text: "a\nb\r\nc "), "Ann: a b c")
        let long = String(repeating: "字", count: LumigramOnDeviceAI.maxMessageLength + 50)
        let line = LumigramOnDeviceAI.line(author: "Me", text: long)
        XCTAssertEqual(line.count, "Me: ".count + LumigramOnDeviceAI.maxMessageLength + 1)
        XCTAssertTrue(line.hasSuffix("…"))
    }

    func testEstimateIsConservativeForChineseAndLatin() {
        // Chinese: about one token a character; Latin: about four characters a token.
        XCTAssertGreaterThanOrEqual(LumigramOnDeviceAI.estimatedTokens(String(repeating: "好", count: 300)), 300)
        XCTAssertGreaterThanOrEqual(LumigramOnDeviceAI.estimatedTokens(String(repeating: "word ", count: 100)), 125)
    }

    func testChunksKeepOrderAndFitBudget() {
        let lines = (0 ..< 200).map { "Person \($0): " + String(repeating: "x", count: 60) }
        let chunks = LumigramOnDeviceAI.chunks(lines, budget: 500, maxChunks: 100)
        XCTAssertEqual(chunks.flatMap { $0 }, lines)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(chunk.map { LumigramOnDeviceAI.estimatedTokens($0) + 1 }.reduce(0, +), 500)
        }
    }

    func testChunksKeepTheNewestWhenTooMany() {
        let lines = (0 ..< 200).map { "P\($0): " + String(repeating: "y", count: 60) }
        let chunks = LumigramOnDeviceAI.chunks(lines, budget: 500, maxChunks: 2)
        XCTAssertEqual(chunks.count, 2)
        let kept = chunks.flatMap { $0 }
        XCTAssertEqual(kept.last, lines.last)
        XCTAssertEqual(kept, Array(lines.suffix(kept.count)))
    }

    func testChunksCutAnOversizedLine() {
        let chunks = LumigramOnDeviceAI.chunks(["Ann: " + String(repeating: "长", count: 5000)], budget: 300)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertLessThanOrEqual(LumigramOnDeviceAI.estimatedTokens(chunks[0][0]), 300)
        XCTAssertTrue(LumigramOnDeviceAI.chunks(["a"], budget: 0).isEmpty)
    }

    func testSummaryPoints() {
        let text = "Here:\n- Ann moved dinner to 8.\n\n• Bob asks if you come\n* 3.5 hours left\n1. 周五开会\n2、带电脑"
        XCTAssertEqual(LumigramOnDeviceAI.summaryPoints(text), ["Here:", "Ann moved dinner to 8.", "Bob asks if you come", "3.5 hours left", "周五开会", "带电脑"])
    }

    func testReplies() {
        let text = "1. \"Sounds good!\"\n2. 好的，马上到\n- Me: Can we do 9?\n3. Sounds good!\n4. One more"
        XCTAssertEqual(LumigramOnDeviceAI.replies(text), ["Sounds good!", "好的，马上到", "Can we do 9?"])
        XCTAssertEqual(LumigramOnDeviceAI.replies("「行」\n\n"), ["行"])
        XCTAssertTrue(LumigramOnDeviceAI.replies(String(repeating: "a", count: 300)).isEmpty)
    }

    func testSettingSyncs() {
        XCTAssertEqual(LumigramSettings.sync[LumigramSettings.Keys.onDeviceAI.name], .iCloud)
    }

    func testSummarizeActionNeedsManyUnreadAndAReadyModel() {
        var opened: (Int64, Int64)?
        LumigramOnDeviceAI.summarize = { opened = ($0, $1) }
        defer {
            LumigramOnDeviceAI.isReady = nil
            LumigramOnDeviceAI.summarize = nil
        }
        LumigramOnDeviceAI.isReady = nil
        XCTAssertNil(lumigramSummarizeAction(account: 1, chat: 2, unread: 50, languageCode: "en"))
        LumigramOnDeviceAI.isReady = { true }
        XCTAssertNil(lumigramSummarizeAction(account: 1, chat: 2, unread: LumigramOnDeviceAI.summaryThreshold - 1, languageCode: "en"))
        let action = lumigramSummarizeAction(account: 1, chat: 2, unread: LumigramOnDeviceAI.summaryThreshold, languageCode: "zh-hans")
        XCTAssertEqual(action?.title, "总结未读消息")
        action?.run()
        XCTAssertEqual(opened?.0, 1)
        XCTAssertEqual(opened?.1, 2)
    }
}
