#if canImport(UIKit)
import Foundation
import UIKit

// The lock in the message field (`ChatTextInputAccessoryItem.lumigramLock`): a symbol tinted like the field's
// other buttons, which the button does with any template image.

/// The lock's symbol for a `LumigramChatLock` raw value: closed when encrypted, open when not, an hourglass while
/// waiting for their key.
public func lumigramLockImage(_ value: Int32) -> UIImage? {
    let name: String
    switch LumigramChatLock(rawValue: value & ~LumigramChatLock.keyChangedFlag) ?? .notEncrypted {
    case .encrypted:
        name = "lock"
    case .notEncrypted:
        name = "lock.open"
    case .waiting:
        name = "hourglass"
    }
    let configuration = UIImage.SymbolConfiguration(pointSize: 18.0, weight: .regular)
    // A key change the user hasn't dealt with: the same lock with a warning badge, until Verify, Trust or Keep
    // Previous Key.
    let changed = value & LumigramChatLock.keyChangedFlag != 0 ? UIImage(systemName: name + ".trianglebadge.exclamationmark", withConfiguration: configuration) : nil
    return (changed ?? UIImage(systemName: name, withConfiguration: configuration))?.withRenderingMode(.alwaysTemplate)
}

/// What VoiceOver says for the lock.
public func lumigramLockLabel(_ value: Int32, languageCode: String) -> String {
    let strings = LumigramEncryptionStrings(languageCode: languageCode)
    let text = strings.lock(LumigramChatLock(rawValue: value & ~LumigramChatLock.keyChangedFlag) ?? .notEncrypted)
    return value & LumigramChatLock.keyChangedFlag != 0 ? text + ", " + strings.keyChanged : text
}
#endif
