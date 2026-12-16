import Foundation

/// What an encrypted file is, as its sender describes it in a signed notation: how Lumigram shows it (a photo, a
/// voice message…). It comes from the other side, so it is checked before anything uses it (`validated`).
public struct LumigramMediaDetails: Codable, Equatable {
    public enum Kind: String, Codable {
        case photo, video, round, voice, audio, gif, sticker, file
        /// A text too long for one encrypted message: shown as a text bubble.
        case text
    }

    public var kind: Kind
    public var mimeType: String
    public var width: Int?
    public var height: Int?
    public var duration: Double?
    /// A voice message's waveform, base64.
    public var waveform: String?
    public var title: String?
    public var performer: String?
    public var emoji: String?

    public init(kind: Kind, mimeType: String, width: Int? = nil, height: Int? = nil, duration: Double? = nil, waveform: String? = nil, title: String? = nil, performer: String? = nil, emoji: String? = nil) {
        self.kind = kind
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.duration = duration
        self.waveform = waveform
        self.title = title
        self.performer = performer
        self.emoji = emoji
    }

    /// What kind a Telegram file is sent as, from what its attributes say. A video sticker carries video attributes
    /// too and stays a sticker; an animated video is a GIF.
    public static func kind(sticker: Bool, roundVideo: Bool, video: Bool, voice: Bool, audio: Bool, animated: Bool) -> Kind {
        if sticker {
            return .sticker
        }
        if roundVideo {
            return .round
        }
        if video {
            return animated ? .gif : .video
        }
        if voice {
            return .voice
        }
        return audio ? .audio : .file
    }

    /// The longest media Lumigram shows with a duration: a day.
    public static let maxDuration: Double = 86_400
    public static let maxDimension = 16_384

    /// The details made safe to use: numbers in range (a duration that doesn't fit would stop the app), strings
    /// short, and a kind that matches the file's type, else a plain file. Details from a signature that isn't the
    /// author's only ever make a file (or a long text, which then shows the warning mark). Validating again changes
    /// nothing, so details checked as the author's can be kept and made a file later, once the signer isn't trusted.
    public func validated(signedByAuthor: Bool) -> LumigramMediaDetails {
        let mime = Self.cleanMime(self.mimeType)
        // Telegram draws any file of this type as an animated sticker, so only a sticker keeps it.
        let plainFile = LumigramMediaDetails(kind: .file, mimeType: mime == Self.animatedStickerMime ? "application/octet-stream" : mime)
        if (!signedByAuthor && self.kind != .text) || !Self.fits(self.kind, mime) {
            return plainFile
        }
        var result = LumigramMediaDetails(kind: self.kind, mimeType: self.kind == .sticker ? mime : plainFile.mimeType)
        if let duration = self.duration, duration.isFinite, duration >= 0, duration <= Self.maxDuration {
            result.duration = duration
        }
        let dimension = { (value: Int?) -> Int? in value.flatMap { (1 ... Self.maxDimension).contains($0) ? $0 : nil } }
        result.width = dimension(self.width)
        result.height = dimension(self.height)
        result.waveform = self.waveform.flatMap { $0.utf8.count <= 4096 ? $0 : nil }
        result.title = self.title.map { Self.short($0, 256) }
        result.performer = self.performer.map { Self.short($0, 256) }
        result.emoji = self.emoji.map { Self.short($0, 8) }
        return result
    }

    /// Which reading of a sender's details a decrypted file's stored details come from now.
    public static let reading = 2

    /// Whether details stored by `reading` are read from the file again: a plain file of no known type from before
    /// reading 2, which is what every kind became where the MIME type check refused every type.
    public func isReadAgain(storedBy reading: Int?) -> Bool {
        return (reading ?? 1) < Self.reading && self.kind == .file && self.mimeType == "application/octet-stream"
    }

    /// What a decrypted file adds to the on-device search: a long text's text; else its caption, the name of a file,
    /// video or song and the song's title and performer. Names Lumigram makes up when a file has none say nothing.
    public func searchText(name: String, caption: String, text: String?) -> String {
        if self.kind == .text {
            return text ?? ""
        }
        var parts = [caption]
        if [.file, .video, .audio].contains(self.kind), !Self.madeUpNames.contains(name) {
            parts.append(name)
        }
        if self.kind == .audio {
            parts += [self.title ?? "", self.performer ?? ""]
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The names a sent file gets when it has none of its own.
    public static let madeUpNames: Set<String> = ["file", "photo.jpg", "video.mp4", "voice.ogg", "message.txt"]

    private static let animatedStickerMime = "application/x-tgsticker"

    /// Whether a file of this type can be shown as `kind`.
    private static func fits(_ kind: Kind, _ mime: String) -> Bool {
        switch kind {
        case .photo:
            return mime.hasPrefix("image/")
        case .video, .round:
            return mime.hasPrefix("video/")
        case .gif:
            return mime.hasPrefix("video/") || mime == "image/gif"
        case .voice, .audio:
            return mime.hasPrefix("audio/")
        case .sticker:
            return mime == "image/webp" || mime == "video/webm" || mime == animatedStickerMime
        case .file, .text:
            return true
        }
    }

    private static let mimeBytes = Set("abcdefghijklmnopqrstuvwxyz0123456789!#$&^_.+-/".utf8)

    /// A MIME type as `type/subtype` in plain ASCII, lowercase, else the generic one. Checked byte by byte, with
    /// nothing from Foundation: the earlier check, which used `CharacterSet`, refused every type in the app on
    /// iOS 27.2.1, and every kind became a plain file.
    private static func cleanMime(_ mime: String) -> String {
        let slash = UInt8(ascii: "/")
        let lower = mime.utf8.map { (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains($0) ? $0 | 0x20 : $0 }
        guard lower.count <= 127, lower.first != slash, lower.last != slash, lower.filter({ $0 == slash }).count == 1, lower.allSatisfy({ Self.mimeBytes.contains($0) }) else {
            return "application/octet-stream"
        }
        return String(decoding: lower, as: UTF8.self)
    }

    private static func short(_ text: String, _ limit: Int) -> String {
        let plain = text.filter { !$0.isNewline }
        return plain.count <= limit ? plain : String(plain.prefix(limit))
    }
}
