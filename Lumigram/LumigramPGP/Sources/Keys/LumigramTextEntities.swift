import Foundation

/// A message's formatting as Telegram keeps it (bold, a link, a custom emoji…), carried with an encrypted message in
/// a notation of its signature, `entities@lumigram.lumysia.net`: encrypted and signed with the text, and ignored by
/// other OpenPGP apps, which show the plain text (a custom emoji as the emoji it stands for). Ranges count UTF-16
/// code units, as Telegram does. Links, usernames, hashtags and the like aren't carried: the chat finds them in the
/// text again.
///
/// The value is a JSON array of `[kind, offset, length, argument?]`; 64-bit ids are strings, so any JSON reader keeps
/// them exact. It comes from the other side, so reading keeps only what fits the text and skips kinds it doesn't
/// know.
public struct LumigramTextEntity: Equatable {
    public enum Kind: Equatable {
        case bold, italic, underline, strikethrough, spoiler, code
        case pre(language: String?)
        case textUrl(String)
        /// A user named by id, Telegram's mention of someone without a username.
        case textMention(userId: Int64)
        case blockQuote(collapsed: Bool)
        /// The emoji's document id; Telegram fetches the emoji itself.
        case customEmoji(fileId: Int64)
        /// A date shown in the reader's time zone; `format` is Telegram's format flags.
        case date(timestamp: Int32, format: Int32?)
    }

    public let range: Range<Int>
    public let kind: Kind

    public init(range: Range<Int>, kind: Kind) {
        self.range = range
        self.kind = kind
    }

    public static let notation = "entities@lumigram.lumysia.net"
    /// The notation's value at most, in bytes: room for every entity a full message can hold, while a caption still
    /// fits beside it in a file's signature.
    public static let maxEncoded = 16 * 1024
    static let maxURL = 4096
    static let maxLanguage = 64
    /// A custom emoji stands for one emoji; a longer range would hide text behind it.
    static let maxCustomEmojiLength = 32
    static let maxUserId: Int64 = 1 << 52

    /// The notation's value for `entities` of `text`, nil when there is nothing to carry. Entities that don't fit the
    /// text are left out, and so are the last ones if the value would grow past `maxEncoded`.
    public static func encode(_ entities: [LumigramTextEntity], text: String) -> String? {
        let length = text.utf16.count
        var encoded: [String] = []
        var size = 2
        for entity in entities where entity.fits(length) {
            guard let entry = try? JSONSerialization.data(withJSONObject: entity.fields, options: [.withoutEscapingSlashes]), let string = String(data: entry, encoding: .utf8) else {
                continue
            }
            size += string.utf8.count + 1
            if size > self.maxEncoded {
                break
            }
            encoded.append(string)
        }
        return encoded.isEmpty ? nil : "[" + encoded.joined(separator: ",") + "]"
    }

    /// The entities in a notation's value that fit `text`; anything malformed, unknown or out of range is skipped.
    public static func decode(_ value: String, text: String) -> [LumigramTextEntity] {
        guard value.utf8.count <= self.maxEncoded, let entries = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [Any] else {
            return []
        }
        let length = text.utf16.count
        return entries.compactMap { entry in
            guard let fields = entry as? [Any], let entity = LumigramTextEntity(fields: fields), entity.fits(length) else {
                return nil
            }
            return entity
        }
    }

    private func fits(_ textLength: Int) -> Bool {
        guard self.range.lowerBound >= 0, !self.range.isEmpty, self.range.upperBound <= textLength else {
            return false
        }
        switch self.kind {
        case let .textUrl(url):
            return !url.isEmpty && url.utf8.count <= Self.maxURL
        case let .textMention(userId):
            return (1 ... Self.maxUserId).contains(userId)
        case let .customEmoji(fileId):
            return fileId != 0 && self.range.count <= Self.maxCustomEmojiLength
        case let .pre(language):
            return (language?.utf8.count ?? 0) <= Self.maxLanguage
        case let .date(timestamp, _):
            return timestamp > 0
        case .bold, .italic, .underline, .strikethrough, .spoiler, .code, .blockQuote:
            return true
        }
    }

    private var fields: [Any] {
        let head: [Any] = [self.code, self.range.lowerBound, self.range.count]
        switch self.kind {
        case let .pre(language):
            return head + (language.map { [$0] } ?? [])
        case let .textUrl(url):
            return head + [url]
        case let .textMention(userId):
            return head + [String(userId)]
        case let .customEmoji(fileId):
            return head + [String(fileId)]
        case let .date(timestamp, format):
            return head + [Int(timestamp)] + (format.map { [Int($0)] } ?? [])
        case .bold, .italic, .underline, .strikethrough, .spoiler, .code, .blockQuote:
            return head
        }
    }

    private var code: String {
        switch self.kind {
        case .bold: return "b"
        case .italic: return "i"
        case .underline: return "u"
        case .strikethrough: return "s"
        case .spoiler: return "sp"
        case .code: return "c"
        case .pre: return "pre"
        case .textUrl: return "a"
        case .textMention: return "m"
        case let .blockQuote(collapsed): return collapsed ? "qc" : "q"
        case .customEmoji: return "e"
        case .date: return "d"
        }
    }

    private init?(fields: [Any]) {
        guard fields.count >= 3, let code = fields[0] as? String, let offset = Self.integer(fields[1]), let length = Self.integer(fields[2]), offset >= 0, length > 0, offset <= Int.max - length else {
            return nil
        }
        let argument = fields.count > 3 ? fields[3] : nil
        let kind: Kind
        switch code {
        case "b": kind = .bold
        case "i": kind = .italic
        case "u": kind = .underline
        case "s": kind = .strikethrough
        case "sp": kind = .spoiler
        case "c": kind = .code
        case "pre": kind = .pre(language: argument as? String)
        case "q": kind = .blockQuote(collapsed: false)
        case "qc": kind = .blockQuote(collapsed: true)
        case "a":
            guard let url = argument as? String else {
                return nil
            }
            kind = .textUrl(url)
        case "m":
            guard let userId = (argument as? String).flatMap({ Int64($0) }) else {
                return nil
            }
            kind = .textMention(userId: userId)
        case "e":
            guard let fileId = (argument as? String).flatMap({ Int64($0) }) else {
                return nil
            }
            kind = .customEmoji(fileId: fileId)
        case "d":
            guard let timestamp = argument.flatMap(Self.integer).flatMap({ Int32(exactly: $0) }) else {
                return nil
            }
            let format = fields.count > 4 ? Self.integer(fields[4]).flatMap { Int32(exactly: $0) } : nil
            kind = .date(timestamp: timestamp, format: format)
        default:
            return nil
        }
        self.init(range: offset ..< offset + length, kind: kind)
    }

    /// A JSON number that is a whole number.
    private static func integer(_ value: Any) -> Int? {
        if let number = value as? Int {
            return number
        }
        return (value as? NSNumber).flatMap { Int(exactly: $0.doubleValue) }
    }
}
