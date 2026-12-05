import Foundation
import TelegramPresentationData
import LumigramBase
import LumigramCore
import LumigramText

extension LumigramStrings {
    /// Lumigram's texts in the language Telegram shows: a custom language pack's own code first, then the official
    /// language it is based on. Remembers it for places that have no PresentationStrings (`app`).
    public init(_ strings: PresentationStrings) {
        let codes = [strings.primaryComponent.languageCode, strings.baseLanguageCode]
        LumigramStrings.remember(languageCodes: codes)
        self.init(languageCodes: codes)
    }

    func speedBoost(_ boost: LumigramSpeedBoost) -> String {
        switch boost {
        case .off:
            return self[.speedOff]
        case .medium:
            return self[.speedMedium]
        case .maximum:
            return self[.speedMaximum]
        }
    }
}
