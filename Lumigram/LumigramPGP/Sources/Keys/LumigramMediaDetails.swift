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

    /// The longest media Lumigram shows with a duration: a day.
    public static let maxDuration: Double = 86_400
    public static let maxDimension = 16_384

    /// The details made safe to use: numbers in range (a duration that doesn't fit would stop the app), strings
    /// short, and a kind that matches the file's type, else a plain file. Details from a signature that isn't the
    /// author's only ever make a file (or a long text, which then shows the warning mark).
    public func validated(signedByAuthor: Bool) -> LumigramMediaDetails {
        let mime = Self.cleanMime(self.mimeType)
        var result = LumigramMediaDetails(kind: self.kind, mimeType: mime)
        if !signedByAuthor && self.kind != .text {
            result.kind = .file
            return result
        }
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
        let fits: Bool
        switch self.kind {
        case .photo:
            fits = mime.hasPrefix("image/")
        case .video, .round:
            fits = mime.hasPrefix("video/")
        case .gif:
            fits = mime.hasPrefix("video/") || mime == "image/gif"
        case .voice, .audio:
            fits = mime.hasPrefix("audio/")
        case .sticker:
            fits = mime == "image/webp" || mime == "video/webm" || mime == "application/x-tgsticker"
        case .file, .text:
            fits = true
        }
        if !fits {
            result = LumigramMediaDetails(kind: .file, mimeType: mime)
        }
        return result
    }

    /// A MIME type as `type/subtype` in plain ASCII, else the generic one.
    private static func cleanMime(_ mime: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789!#$&^_.+-/")
        let lower = mime.lowercased()
        guard lower.utf8.count <= 127, lower.split(separator: "/", omittingEmptySubsequences: false).count == 2, !lower.hasPrefix("/"), !lower.hasSuffix("/"), lower.unicodeScalars.allSatisfy(allowed.contains) else {
            return "application/octet-stream"
        }
        return lower
    }

    private static func short(_ text: String, _ limit: Int) -> String {
        let plain = text.filter { !$0.isNewline }
        return plain.count <= limit ? plain : String(plain.prefix(limit))
    }
}
