import Foundation

/// The languages Telegram's iOS app offers in Settings > Language (langpack.getLanguages for "ios"), each with its
/// table of Lumigram's texts. The raw value is Telegram's language code.
public enum LumigramLanguage: String, CaseIterable {
    case en // English
    case am // Amharic
    case ar // Arabic
    case be // Belarusian
    case bg // Bulgarian
    case my // Burmese
    case ca // Catalan
    case zhHans = "zh-hans" // Chinese (Simplified)
    case zhHant = "zh-hant" // Chinese (Traditional)
    case hr // Croatian
    case cs // Czech
    case nl // Dutch
    case fil // Filipino
    case fi // Finnish
    case fr // French
    case de // German
    case el // Greek
    case he // Hebrew
    case hi // Hindi
    case hu // Hungarian
    case id // Indonesian
    case ga // Irish
    case it // Italian
    case ja // Japanese
    case kk // Kazakh
    case km // Khmer
    case ko // Korean
    case lt // Lithuanian
    case ms // Malay
    case nb // Norwegian (Bokmål)
    case fa // Persian
    case pl // Polish
    case ptBR = "pt-br" // Portuguese (Brazil)
    case ro // Romanian
    case ru // Russian
    case sr // Serbian
    case sk // Slovak
    case es // Spanish
    case sv // Swedish
    case ta // Tamil
    case th // Thai
    case tr // Turkish
    case uk // Ukrainian
    case ur // Urdu
    case uz // Uzbek
    case vi // Vietnamese

    /// The language for one of Telegram's language codes (an official one such as "pt-br", a custom pack's such as
    /// "de-formal", or a system one such as "zh-Hant-TW"), nil when Lumigram has none close to it.
    public init?(code: String) {
        let code = code.lowercased().replacingOccurrences(of: "_", with: "-")
        if let language = LumigramLanguage(rawValue: code) {
            self = language
            return
        }
        let parts = code.split(separator: "-").map(String.init)
        if let first = parts.first, let language = LumigramLanguage.closest(first, region: parts.dropFirst()) {
            self = language
        } else if parts.contains("zh") {
            self = LumigramLanguage.closest("zh", region: parts.dropFirst())!
        } else {
            return nil
        }
    }

    private static func closest(_ language: String, region: ArraySlice<String>) -> LumigramLanguage? {
        switch language {
        case "zh":
            return region.contains(where: { ["hant", "tw", "hk", "mo"].contains($0) }) ? .zhHant : .zhHans
        case "pt":
            return .ptBR
        case "no", "nn":
            return .nb
        case "tl":
            return .fil
        case "iw":
            return .he
        case "in":
            return .id
        default:
            return LumigramLanguage(rawValue: language)
        }
    }

    var isRightToLeft: Bool {
        switch self {
        case .ar, .fa, .he, .ur:
            return true
        default:
            return false
        }
    }

    var table: [LumigramStrings.Key: String] {
        switch self {
        case .en:
            return Table.en
        case .am:
            return Table.am
        case .ar:
            return Table.ar
        case .be:
            return Table.be
        case .bg:
            return Table.bg
        case .my:
            return Table.my
        case .ca:
            return Table.ca
        case .zhHans:
            return Table.zhHans
        case .zhHant:
            return Table.zhHant
        case .hr:
            return Table.hr
        case .cs:
            return Table.cs
        case .nl:
            return Table.nl
        case .fil:
            return Table.fil
        case .fi:
            return Table.fi
        case .fr:
            return Table.fr
        case .de:
            return Table.de
        case .el:
            return Table.el
        case .he:
            return Table.he
        case .hi:
            return Table.hi
        case .hu:
            return Table.hu
        case .id:
            return Table.id
        case .ga:
            return Table.ga
        case .it:
            return Table.it
        case .ja:
            return Table.ja
        case .kk:
            return Table.kk
        case .km:
            return Table.km
        case .ko:
            return Table.ko
        case .lt:
            return Table.lt
        case .ms:
            return Table.ms
        case .nb:
            return Table.nb
        case .fa:
            return Table.fa
        case .pl:
            return Table.pl
        case .ptBR:
            return Table.ptBR
        case .ro:
            return Table.ro
        case .ru:
            return Table.ru
        case .sr:
            return Table.sr
        case .sk:
            return Table.sk
        case .es:
            return Table.es
        case .sv:
            return Table.sv
        case .ta:
            return Table.ta
        case .th:
            return Table.th
        case .tr:
            return Table.tr
        case .uk:
            return Table.uk
        case .ur:
            return Table.ur
        case .uz:
            return Table.uz
        case .vi:
            return Table.vi
        }
    }
}

/// One table per language, in `Languages/<code>.swift`.
enum Table {
    typealias Key = LumigramStrings.Key
}
