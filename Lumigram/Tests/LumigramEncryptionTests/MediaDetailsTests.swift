import Foundation
import XCTest
@testable import LumigramEncryptionRules

/// Media details come from the sender: whatever they say, nothing out of range reaches the media views.
final class MediaDetailsTests: XCTestCase {
    private func decode(_ json: String) throws -> LumigramMediaDetails {
        return try JSONDecoder().decode(LumigramMediaDetails.self, from: Data(json.utf8))
    }

    func testHugeDurationIsDropped() throws {
        let details = try self.decode(#"{"kind":"voice","mimeType":"audio/ogg","duration":1e300}"#).validated(signedByAuthor: true)
        XCTAssertEqual(details.kind, .voice)
        XCTAssertNil(details.duration)
        for bad in [-1.0, Double.infinity, -Double.infinity, Double.nan, LumigramMediaDetails.maxDuration + 1] {
            XCTAssertNil(LumigramMediaDetails(kind: .video, mimeType: "video/mp4", duration: bad).validated(signedByAuthor: true).duration, "\(bad)")
        }
        XCTAssertEqual(LumigramMediaDetails(kind: .video, mimeType: "video/mp4", duration: 12.5).validated(signedByAuthor: true).duration, 12.5)
    }

    func testDimensionsAndStringsAreBounded() {
        let details = LumigramMediaDetails(kind: .audio, mimeType: "audio/mpeg", width: 0, height: 1_000_000, waveform: String(repeating: "A", count: 10_000), title: String(repeating: "\u{0301}", count: 65_536) + "t", performer: "a\nb", emoji: String(repeating: "😀", count: 50)).validated(signedByAuthor: true)
        XCTAssertNil(details.width)
        XCTAssertNil(details.height)
        XCTAssertNil(details.waveform)
        XCTAssertLessThanOrEqual(details.title?.count ?? 0, 256)
        XCTAssertEqual(details.performer, "ab")
        XCTAssertEqual(details.emoji?.count, 8)
    }

    func testKindMustMatchTheType() {
        XCTAssertEqual(LumigramMediaDetails(kind: .photo, mimeType: "application/pdf").validated(signedByAuthor: true).kind, .file)
        XCTAssertEqual(LumigramMediaDetails(kind: .voice, mimeType: "video/mp4").validated(signedByAuthor: true).kind, .file)
        XCTAssertEqual(LumigramMediaDetails(kind: .sticker, mimeType: "image/png").validated(signedByAuthor: true).kind, .file)
        XCTAssertEqual(LumigramMediaDetails(kind: .gif, mimeType: "image/gif").validated(signedByAuthor: true).kind, .gif)
        XCTAssertEqual(LumigramMediaDetails(kind: .photo, mimeType: "IMAGE/JPEG").validated(signedByAuthor: true).mimeType, "image/jpeg")
        XCTAssertEqual(LumigramMediaDetails(kind: .file, mimeType: "text/html; x=\"<b>\"").validated(signedByAuthor: true).mimeType, "application/octet-stream")
    }

    func testDetailsFromSomeoneElsesSignatureOnlyMakeAFile() {
        let photo = LumigramMediaDetails(kind: .photo, mimeType: "image/jpeg", width: 10, height: 10)
        XCTAssertEqual(photo.validated(signedByAuthor: false), LumigramMediaDetails(kind: .file, mimeType: "image/jpeg"))
        XCTAssertEqual(LumigramMediaDetails(kind: .text, mimeType: "text/plain").validated(signedByAuthor: false).kind, .text, "shown with the warning mark")
    }
}
