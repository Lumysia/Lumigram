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

    func testATypeIsPlainTypeSlashSubtype() {
        let cleaned = { (mime: String) in LumigramMediaDetails(kind: .file, mimeType: mime).validated(signedByAuthor: true).mimeType }
        for mime in ["text/plain", "audio/ogg", "image/webp", "video/webm", "application/vnd.ms-excel", "image/svg+xml", "application/x-7z-compressed", "a/b"] {
            XCTAssertEqual(cleaned(mime), mime)
        }
        XCTAssertEqual(cleaned("Audio/OGG"), "audio/ogg")
        XCTAssertEqual(cleaned("application/" + String(repeating: "a", count: 115)).count, 127)
        for mime in ["", "/", "audio", "audio/", "/ogg", "audio/ogg/x", "audio//ogg", "audio/ogg; codecs=opus", "audio /ogg", "audio/ogg\n", "audio/ögg", "аudio/ogg", "audio/\u{212A}", "audio/ogg\u{0}", "application/" + String(repeating: "a", count: 116)] {
            XCTAssertEqual(cleaned(mime), "application/octet-stream", mime)
        }
    }

    func testAPlainFileFromAnEarlierReadingIsReadAgain() {
        let plain = LumigramMediaDetails(kind: .file, mimeType: "application/octet-stream")
        XCTAssertTrue(plain.isReadAgain(storedBy: nil))
        XCTAssertTrue(plain.isReadAgain(storedBy: 1))
        XCTAssertFalse(plain.isReadAgain(storedBy: LumigramMediaDetails.reading))
        XCTAssertFalse(LumigramMediaDetails(kind: .file, mimeType: "application/pdf").isReadAgain(storedBy: nil))
        XCTAssertFalse(LumigramMediaDetails(kind: .text, mimeType: "application/octet-stream").isReadAgain(storedBy: nil))
        XCTAssertFalse(LumigramMediaDetails(kind: .voice, mimeType: "audio/ogg").isReadAgain(storedBy: nil))
    }

    func testDetailsFromSomeoneElsesSignatureOnlyMakeAFile() {
        let photo = LumigramMediaDetails(kind: .photo, mimeType: "image/jpeg", width: 10, height: 10)
        XCTAssertEqual(photo.validated(signedByAuthor: false), LumigramMediaDetails(kind: .file, mimeType: "image/jpeg"))
        XCTAssertEqual(LumigramMediaDetails(kind: .text, mimeType: "text/plain").validated(signedByAuthor: false).kind, .text, "shown with the warning mark")
    }

    /// Each kind Telegram sends, from the attributes its files carry.
    func testSentKindFollowsTelegramsAttributes() {
        typealias Kind = LumigramMediaDetails.Kind
        let kind = { (sticker: Bool, round: Bool, video: Bool, voice: Bool, audio: Bool, animated: Bool) -> Kind in
            LumigramMediaDetails.kind(sticker: sticker, roundVideo: round, video: video, voice: voice, audio: audio, animated: animated)
        }
        XCTAssertEqual(kind(true, false, false, false, false, false), .sticker, "static or animated sticker")
        XCTAssertEqual(kind(true, false, true, false, false, false), .sticker, "a video sticker carries video attributes")
        XCTAssertEqual(kind(false, false, true, false, false, true), .gif)
        XCTAssertEqual(kind(false, true, true, false, false, false), .round)
        XCTAssertEqual(kind(false, false, true, false, false, false), .video)
        XCTAssertEqual(kind(false, false, false, true, false, false), .voice)
        XCTAssertEqual(kind(false, false, false, false, true, false), .audio)
        XCTAssertEqual(kind(false, false, false, false, false, true), .file, "animated without video is no GIF")
        XCTAssertEqual(kind(false, false, false, false, false, false), .file)
    }

    /// What Telegram sends for stickers, GIFs, voice and round videos keeps its kind when the author signed it.
    func testEveryMediaKindKeepsItsKind() {
        let cases: [(LumigramMediaDetails.Kind, String)] = [
            (.sticker, "image/webp"), (.sticker, "application/x-tgsticker"), (.sticker, "video/webm"),
            (.gif, "video/mp4"), (.voice, "audio/ogg"), (.round, "video/mp4"), (.video, "video/mp4"), (.photo, "image/jpeg"), (.audio, "audio/mpeg"),
        ]
        for (kind, mime) in cases {
            let details = LumigramMediaDetails(kind: kind, mimeType: mime, width: 512, height: 512, duration: 3, emoji: "🐱").validated(signedByAuthor: true)
            XCTAssertEqual(details.kind, kind, mime)
            XCTAssertEqual(details.mimeType, mime)
            XCTAssertEqual(details.width, 512)
        }
        XCTAssertEqual(LumigramMediaDetails(kind: .sticker, mimeType: "image/webp", emoji: "🐱").validated(signedByAuthor: true).emoji, "🐱")
    }

    /// What a phone writes for each kind it sends reads back as that kind: the details travel as JSON inside a string
    /// of the OpenPGP core's own JSON, there and back.
    func testEveryKindSurvivesItsNotation() throws {
        let sent: [LumigramMediaDetails] = [
            LumigramMediaDetails(kind: .photo, mimeType: "image/jpeg", width: 1280, height: 960),
            LumigramMediaDetails(kind: .video, mimeType: "video/mp4", width: 1280, height: 720, duration: 12.5),
            LumigramMediaDetails(kind: .round, mimeType: "video/mp4", width: 384, height: 384, duration: 4.2),
            LumigramMediaDetails(kind: .gif, mimeType: "video/mp4", width: 320, height: 240, duration: 2),
            LumigramMediaDetails(kind: .voice, mimeType: "audio/ogg", duration: 3, waveform: Data((0 ..< 63).map { UInt8(($0 * 37 + 255) & 0xff) }).base64EncodedString()),
            LumigramMediaDetails(kind: .audio, mimeType: "audio/mpeg", duration: 200, title: "Clair de lune", performer: "Debussy"),
            LumigramMediaDetails(kind: .sticker, mimeType: "image/webp", width: 512, height: 512, emoji: "🥺"),
            LumigramMediaDetails(kind: .sticker, mimeType: "application/x-tgsticker", width: 512, height: 512, emoji: "🥺"),
            LumigramMediaDetails(kind: .sticker, mimeType: "video/webm", width: 512, height: 512, duration: 2.967, emoji: "😭"),
            LumigramMediaDetails(kind: .file, mimeType: "application/pdf"),
            LumigramMediaDetails(kind: .text, mimeType: "text/plain"),
        ]
        for details in sent {
            let notation = try XCTUnwrap(String(data: JSONEncoder().encode(details), encoding: .utf8))
            let request = try JSONSerialization.data(withJSONObject: ["notations": [["name": "media@lumigram.lumysia.net", "value": notation]]])
            let carried = try XCTUnwrap(((try JSONSerialization.jsonObject(with: request) as? [String: Any])?["notations"] as? [[String: String]])?.first?["value"])
            XCTAssertEqual(carried, notation)
            let read = try JSONDecoder().decode(LumigramMediaDetails.self, from: Data(carried.utf8))
            XCTAssertEqual(read.validated(signedByAuthor: true), details, "\(details.kind) \(details.mimeType)")
            XCTAssertEqual(read.validated(signedByAuthor: false).kind, details.kind == .text ? .text : .file)
        }
    }

    /// Details are kept as checked for the author and made a file only when shown from a signer not trusted (yet):
    /// validating again must give what validating once would.
    func testValidatingAgainChangesNothing() {
        let all: [LumigramMediaDetails] = [
            LumigramMediaDetails(kind: .sticker, mimeType: "image/webp", width: 512, height: 512, emoji: "🐱"),
            LumigramMediaDetails(kind: .sticker, mimeType: "application/x-tgsticker"),
            LumigramMediaDetails(kind: .gif, mimeType: "video/mp4", width: 320, height: 240, duration: 2),
            LumigramMediaDetails(kind: .voice, mimeType: "audio/ogg", duration: 1e300, waveform: "AAAA"),
            LumigramMediaDetails(kind: .round, mimeType: "video/mp4", width: 0, height: 384),
            LumigramMediaDetails(kind: .photo, mimeType: "application/pdf"),
            LumigramMediaDetails(kind: .file, mimeType: "application/x-tgsticker"),
            LumigramMediaDetails(kind: .text, mimeType: "text/plain"),
        ]
        for details in all {
            for trusted in [true, false] {
                XCTAssertEqual(details.validated(signedByAuthor: true).validated(signedByAuthor: trusted), details.validated(signedByAuthor: trusted), "\(details.kind) \(trusted)")
            }
        }
        let kept = LumigramMediaDetails(kind: .sticker, mimeType: "image/webp", width: 512, height: 512).validated(signedByAuthor: true)
        XCTAssertEqual(kept.kind, .sticker, "kept for when the signer is trusted")
        XCTAssertEqual(kept.validated(signedByAuthor: false).kind, .file)
    }

    /// A decrypted file is found by what its sender wrote or named, never by the names Lumigram fills in.
    func testSearchTextIsWhatTheSenderWroteOrNamed() {
        let file = LumigramMediaDetails(kind: .file, mimeType: "application/pdf")
        XCTAssertEqual(file.searchText(name: "Lease 2027.pdf", caption: "signed copy", text: nil), "signed copy\nLease 2027.pdf")
        XCTAssertEqual(file.searchText(name: "file", caption: "", text: nil), "")
        let song = LumigramMediaDetails(kind: .audio, mimeType: "audio/mpeg", title: "Clair de lune", performer: "Debussy")
        XCTAssertEqual(song.searchText(name: "track01.mp3", caption: "", text: nil), "track01.mp3\nClair de lune\nDebussy")
        XCTAssertEqual(LumigramMediaDetails(kind: .video, mimeType: "video/mp4").searchText(name: "video.mp4", caption: "", text: nil), "")
        XCTAssertEqual(LumigramMediaDetails(kind: .photo, mimeType: "image/jpeg").searchText(name: "IMG_0001.jpg", caption: "海边", text: nil), "海边", "a photo's name is the camera's, not the sender's")
        XCTAssertEqual(LumigramMediaDetails(kind: .voice, mimeType: "audio/ogg").searchText(name: "voice.ogg", caption: "", text: nil), "")
        XCTAssertEqual(LumigramMediaDetails(kind: .text, mimeType: "text/plain").searchText(name: "message.txt", caption: "", text: "a long letter"), "a long letter")
    }

    /// Telegram draws any file of the animated sticker type as a sticker, so only a sticker keeps that type.
    func testOnlyAStickerIsDrawnAsASticker() {
        XCTAssertEqual(LumigramMediaDetails(kind: .file, mimeType: "application/x-tgsticker").validated(signedByAuthor: true).mimeType, "application/octet-stream")
        XCTAssertEqual(LumigramMediaDetails(kind: .sticker, mimeType: "application/x-tgsticker").validated(signedByAuthor: false), LumigramMediaDetails(kind: .file, mimeType: "application/octet-stream"))
        XCTAssertEqual(LumigramMediaDetails(kind: .photo, mimeType: "application/x-tgsticker").validated(signedByAuthor: true).mimeType, "application/octet-stream")
        XCTAssertEqual(LumigramMediaDetails(kind: .sticker, mimeType: "application/x-tgsticker").validated(signedByAuthor: true).mimeType, "application/x-tgsticker")
    }
}
