#if canImport(UIKit)
import Foundation
import UIKit

// The lock in the message field (`ChatTextInputAccessoryItem.lumigramLock`): a symbol tinted like the field's
// other buttons, which the button does with any template image.
//
// The field's own icons are fixed bitmaps on a 24 pt canvas with about 20 pt of ink and a 1.67 pt line. The
// button sizes its frame from the image it showed before and only then swaps in the new one, so an image whose
// size changes with the state gets stretched into the old one's frame. Every state is therefore drawn at its own
// aspect ratio onto one canvas size, with the lock's body in the same place whether closed or open.

private let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19.0, weight: .medium)
private let badgeConfiguration = UIImage.SymbolConfiguration(pointSize: 9.0, weight: .semibold)
private let badgeGap: CGFloat = 1.5
private var lockImages: [Int32: UIImage] = [:]

/// The lock's symbol for a `LumigramChatLock` raw value: closed when encrypted, open when not, an hourglass while
/// waiting for their key, with a warning badge while a key change waits for the user (until Verify, Trust or Keep
/// Previous Key).
public func lumigramLockImage(_ value: Int32) -> UIImage? {
    if let image = lockImages[value] {
        return image
    }
    guard let closed = UIImage(systemName: "lock", withConfiguration: symbolConfiguration),
          let open = UIImage(systemName: "lock.open", withConfiguration: symbolConfiguration),
          let hourglass = UIImage(systemName: "hourglass", withConfiguration: symbolConfiguration) else {
        return nil
    }
    // The body is centred; the open shackle reaches to the right of it, so the canvas grows evenly to fit it.
    let width = max(24.0, ceil(2.0 * (open.size.width - closed.size.width / 2.0)))
    let canvas = CGSize(width: width, height: 24.0)
    let symbol: UIImage
    var origin = CGPoint(x: floor((width - closed.size.width) / 2.0), y: 0.0)
    switch LumigramChatLock(rawValue: value & ~LumigramChatLock.keyChangedFlag) ?? .notEncrypted {
    case .encrypted:
        symbol = closed
    case .notEncrypted:
        symbol = open
    case .waiting:
        symbol = hourglass
        origin.x = floor((width - hourglass.size.width) / 2.0)
    }
    origin.y = floor((canvas.height - symbol.size.height) / 2.0)
    let badge = value & LumigramChatLock.keyChangedFlag != 0 ? UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration: badgeConfiguration) : nil

    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = false
    let image = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
        symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(at: origin)
        guard let badge = badge?.withTintColor(.black, renderingMode: .alwaysOriginal) else {
            return
        }
        // Over the body's lower right corner, cut out of the lock with a clear ring so it reads as a badge.
        let badgeOrigin = CGPoint(x: floor((width + closed.size.width) / 2.0 - badge.size.width * 0.6), y: canvas.height - badge.size.height)
        for step in 0 ..< 12 {
            let angle = CGFloat(step) * .pi / 6.0
            badge.draw(at: CGPoint(x: badgeOrigin.x + cos(angle) * badgeGap, y: badgeOrigin.y + sin(angle) * badgeGap), blendMode: .destinationOut, alpha: 1.0)
        }
        badge.draw(at: badgeOrigin)
    }.withRenderingMode(.alwaysTemplate)
    lockImages[value] = image
    return image
}

/// What VoiceOver says for the lock.
public func lumigramLockLabel(_ value: Int32, languageCode: String) -> String {
    let strings = LumigramEncryptionStrings(languageCode: languageCode)
    let text = strings.lock(LumigramChatLock(rawValue: value & ~LumigramChatLock.keyChangedFlag) ?? .notEncrypted)
    return value & LumigramChatLock.keyChangedFlag != 0 ? text + ", " + strings.keyChanged : text
}
#endif
