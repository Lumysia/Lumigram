#if canImport(UIKit)
import Foundation
import UIKit

// The lock in the message field (`ChatTextInputAccessoryItem.lumigramLock`): a symbol tinted like the field's
// other buttons, which the button does with any template image.

/// The lock's symbol for a `LumigramChatLock` raw value: closed when encrypted, open when not, an hourglass while
/// waiting for their key.
public func lumigramLockImage(_ value: Int32) -> UIImage? {
    let name: String
    switch LumigramChatLock(rawValue: value) ?? .notEncrypted {
    case .encrypted:
        name = "lock"
    case .notEncrypted:
        name = "lock.open"
    case .waiting:
        name = "hourglass"
    }
    return UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18.0, weight: .regular))?.withRenderingMode(.alwaysTemplate)
}

/// What VoiceOver says for the lock.
public func lumigramLockLabel(_ value: Int32, languageCode: String) -> String {
    return LumigramEncryptionStrings(languageCode: languageCode).lock(LumigramChatLock(rawValue: value) ?? .notEncrypted)
}
#endif
