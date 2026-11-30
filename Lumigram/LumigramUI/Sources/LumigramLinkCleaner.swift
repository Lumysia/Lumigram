import Foundation

/// Removes tracking parameters (utm_*, fbclid, YouTube's si, ...) from web links, using
/// ClearURLs' rules from LumigramLinkRules.swift. A parameter goes only when a rule for
/// that site, or a general tracking rule, names it; everything else stays.
enum LumigramLinkCleaner {
    private struct Provider: Decodable {
        let urlPattern: String
        let rules: [String]
        let exceptions: [String]?
    }

    private final class CompiledProvider {
        let urlPattern: NSRegularExpression
        let rules: [NSRegularExpression]
        let exceptions: [NSRegularExpression]

        init?(_ provider: Provider) {
            guard let urlPattern = Self.compile(provider.urlPattern) else {
                return nil
            }
            self.urlPattern = urlPattern
            self.rules = provider.rules.compactMap { Self.compile("^(?:\($0))$") }
            self.exceptions = (provider.exceptions ?? []).compactMap { Self.compile($0) }
        }

        private static func compile(_ pattern: String) -> NSRegularExpression? {
            return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        }
    }

    private static let providers: [CompiledProvider] = {
        let decoded = try? JSONDecoder().decode([Provider].self, from: Data(lumigramLinkRules.utf8))
        return (decoded ?? []).compactMap { CompiledProvider($0) }
    }()

    /// Telegram's own links use parameters (start, startapp, comment, ...) that must stay.
    private static let untouchedHosts = ["t.me", "telegram.me", "telegram.dog", "telegram.org", "telesco.pe"]

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        return expression.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func clean(_ link: String) -> String {
        guard var components = URLComponents(string: link),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              !untouchedHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              let query = components.percentEncodedQuery else {
            return link
        }
        var rules: [NSRegularExpression] = []
        for provider in providers where matches(provider.urlPattern, link) && !provider.exceptions.contains(where: { matches($0, link) }) {
            rules += provider.rules
        }
        let pairs = query.split(separator: "&", omittingEmptySubsequences: false)
        let kept = pairs.filter { pair in
            let name = String(pair.prefix { $0 != "=" })
            let decodedName = name.removingPercentEncoding ?? name
            return !rules.contains { matches($0, decodedName) }
        }
        guard kept.count < pairs.count else {
            return link
        }
        components.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        return components.string ?? link
    }
}
