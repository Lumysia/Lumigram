import Foundation
import LumigramBase
import LumigramText

extension LumigramStrings {
    private static let languageKey = LumigramDefaults.key("appLanguage")

    /// For places without Telegram's strings, such as the notification service: the language the app showed last,
    /// else the device's.
    public static var app: LumigramStrings {
        return LumigramStrings(languageCodes: (LumigramDefaults.store.stringArray(forKey: languageKey) ?? []) + Locale.preferredLanguages)
    }

    /// Notes the app's language for `app`; writes only when it changed.
    public static func remember(languageCodes: [String]) {
        if LumigramDefaults.store.stringArray(forKey: languageKey) != languageCodes {
            LumigramDefaults.store.set(languageCodes, forKey: languageKey)
        }
    }
}
