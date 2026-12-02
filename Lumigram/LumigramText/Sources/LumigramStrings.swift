import Foundation

/// Lumigram's own interface text in the language Telegram shows. Telegram's strings come from server language packs
/// that know nothing of ours, so every text has a stable key (`Key`) and one table per language
/// (`Sources/Languages`); a text a table lacks falls back to English.
public struct LumigramStrings {
    public let language: LumigramLanguage
    private let table: [Key: String]

    public init(language: LumigramLanguage) {
        self.language = language
        self.table = language.table
    }

    /// The first of Telegram's language codes Lumigram has a table for, English if none: a custom language pack's
    /// own code first, then the official language it is based on.
    public init(languageCodes: [String]) {
        self.init(language: languageCodes.lazy.compactMap(LumigramLanguage.init(code:)).first ?? .en)
    }

    public init(languageCode: String) {
        self.init(languageCodes: [languageCode])
    }

    public subscript(_ key: Key) -> String {
        let text = self.table[key] ?? Table.en[key] ?? key.rawValue
        return self.language.isRightToLeft && LumigramStrings.startsLeftToRight(text) ? "\u{200F}" + text : text
    }

    /// A text with placeholders, each `{name}` replaced by its value in one pass, so a value is never read as a
    /// placeholder itself.
    public subscript(_ key: Key, _ values: KeyValuePairs<String, String>) -> String {
        let text = self[key]
        var result = ""
        var rest = text[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open]
            let name = rest[rest.index(after: open)..<close]
            if let value = values.first(where: { $0.key == name })?.value {
                result += value
            } else {
                result += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }

    /// Whether a text's first letter is written left to right (Latin, Cyrillic and the like, or a placeholder), so in a
    /// right-to-left language it would lay out as a left-to-right paragraph; a leading right-to-left mark keeps it
    /// right to left like the language's other texts.
    static func startsLeftToRight(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF:
                return false
            default:
                if CharacterSet.letters.contains(scalar) {
                    return true
                }
            }
        }
        return false
    }

    /// The placeholder names in a text, as `{name}` marks them.
    public static func placeholders(in text: String) -> Set<String> {
        var names = Set<String>()
        var rest = text[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            names.insert(String(rest[rest.index(after: open)..<close]))
            rest = rest[rest.index(after: close)...]
        }
        return names
    }
}
