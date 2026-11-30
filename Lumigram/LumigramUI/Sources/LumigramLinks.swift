import Foundation
import TextFormat
import LumigramCore

/// A link without tracking parameters, or the link itself when the setting is off.
public func lumigramCleanedLink(_ link: String) -> String {
    return LumigramSettings.shared[.cleanLinks] ? LumigramLinkCleaner.clean(link) : link
}

/// Message text with the tracking parameters removed from every web link in it,
/// both typed or pasted ones and the targets of text links.
public func lumigramCleanedLinks(in text: NSAttributedString) -> NSAttributedString {
    guard LumigramSettings.shared[.cleanLinks] else {
        return text
    }
    let result = NSMutableAttributedString(attributedString: text)
    var textLinks: [(NSRange, String)] = []
    result.enumerateAttribute(ChatTextInputAttributes.textUrl, in: NSRange(location: 0, length: result.length), options: []) { value, range, _ in
        if let value = value as? ChatTextInputTextUrlAttribute {
            textLinks.append((range, value.url))
        }
    }
    for (range, link) in textLinks where LumigramLinkCleaner.clean(link) != link {
        result.addAttribute(ChatTextInputAttributes.textUrl, value: ChatTextInputTextUrlAttribute(url: LumigramLinkCleaner.clean(link)), range: range)
    }
    let links = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(in: result.string, options: [], range: NSRange(location: 0, length: result.length)) ?? []
    for match in links.reversed() {
        let link = (result.string as NSString).substring(with: match.range)
        let cleaned = LumigramLinkCleaner.clean(link)
        if cleaned != link {
            result.replaceCharacters(in: match.range, with: cleaned)
        }
    }
    return result
}
