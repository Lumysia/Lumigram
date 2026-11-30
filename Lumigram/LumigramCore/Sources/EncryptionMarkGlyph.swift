#if canImport(UIKit)
import Foundation
import UIKit
import CoreText

// The 🔒 or ⚠️ that `lumigramEncryptionMark` puts before a message's time is drawn by the date node as a symbol in
// the time's own colour, like the read checks next to it, in every bubble, media and service style. The time string
// keeps the emoji, so anything else reading it (VoiceOver) still says what it is.

private let markAttribute = "LumigramEncryptionMark"

/// The symbol standing for a mark, with what it is drawn with. Equal values make equal time texts, so the date
/// node doesn't lay out an unchanged time again.
private final class MarkGlyph: NSObject {
    let name: String
    let image: UIImage
    let color: UIColor
    let ascent: CGFloat

    init(name: String, image: UIImage, color: UIColor, ascent: CGFloat) {
        self.name = name
        self.image = image
        self.color = color
        self.ascent = ascent
    }

    var key: String {
        return "\(self.name):\(self.image.size.width):\(self.image.size.height):\(self.color.description)"
    }

    override func isEqual(_ object: Any?) -> Bool {
        return (object as? MarkGlyph)?.key == self.key
    }

    override var hash: Int {
        return self.key.hashValue
    }
}

private func symbolName(_ mark: String) -> String? {
    switch mark {
    case LumigramEncryption.lockMark:
        return "lock.fill"
    case LumigramEncryption.warningMark:
        return "exclamationmark.triangle.fill"
    case LumigramEncryption.signedMark:
        return "signature"
    default:
        return nil
    }
}

/// The time text: `text` in its font and colour, with the mark, if there is one, replaced by room for its symbol (a
/// figure space widened to the symbol's width).
private func dateText(_ text: String, font: UIFont, textColor: UIColor) -> NSAttributedString {
    let result = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: textColor])
    for mark in [LumigramEncryption.lockMark, LumigramEncryption.warningMark, LumigramEncryption.signedMark] {
        let range = (text as NSString).range(of: mark + " ")
        guard range.location != NSNotFound, let name = symbolName(mark) else {
            continue
        }
        let configuration = UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium, scale: .small)
        guard let image = UIImage(systemName: name, withConfiguration: configuration) else {
            continue
        }
        let slot = NSAttributedString(string: "\u{2007}", attributes: [.font: font])
        let slotWidth = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(slot), nil, nil, nil))
        result.replaceCharacters(in: NSRange(location: range.location, length: (mark as NSString).length), with: NSAttributedString(string: "\u{2007}", attributes: [
            .font: font,
            .foregroundColor: UIColor.clear,
            .kern: ceil(image.size.width) - slotWidth,
            NSAttributedString.Key(markAttribute): MarkGlyph(name: name, image: image, color: textColor, ascent: font.ascender),
        ]))
        break
    }
    return result
}

private let markLayerName = "lumigram.encryptionMark"
private let tinted = NSCache<NSString, UIImage>()

private func tintedImage(_ glyph: MarkGlyph) -> UIImage {
    let key = glyph.key as NSString
    if let image = tinted.object(forKey: key) {
        return image
    }
    let image = UIGraphicsImageRenderer(size: glyph.image.size).image { _ in
        glyph.image.withTintColor(glyph.color, renderingMode: .alwaysOriginal).draw(at: .zero)
    }
    tinted.setObject(image, forKey: key)
    return image
}

/// The date node's time, laid out by `layout` from its attributed text; applying it also puts the mark's symbol in
/// the room left for it, on the time's baseline, or removes a symbol left from an earlier message. `rects` finds that
/// room in the layout (TextNodeLayout.allAttributeRects), `layer` is the text node's layer.
public func lumigramDateLayout<Layout, Node>(_ text: String, font: UIFont, textColor: UIColor, layout makeLayout: (NSAttributedString) -> (Layout, () -> Node), rects: (Layout, String) -> [(Any, CGRect)], layer: @escaping (Node) -> CALayer) -> (Layout, () -> Node) {
    let (layout, apply) = makeLayout(dateText(text, font: font, textColor: textColor))
    let mark = rects(layout, markAttribute).first.flatMap { entry -> (MarkGlyph, CGRect)? in
        guard let glyph = entry.0 as? MarkGlyph else {
            return nil
        }
        return (glyph, entry.1)
    }
    return (layout, {
        let node = apply()
        let textLayer = layer(node)
        let existing = textLayer.sublayers?.first { $0.name == markLayerName }
        guard let mark else {
            existing?.removeFromSuperlayer()
            return node
        }
        let (glyph, rect) = mark
        let image = tintedImage(glyph)
        let markLayer = existing ?? CALayer()
        if existing == nil {
            markLayer.name = markLayerName
            textLayer.addSublayer(markLayer)
        }
        // The symbol's own baseline (above its bottom) on the time's baseline, both rounded to whole pixels.
        let baseline = rect.minY + glyph.ascent
        let size = image.size
        let belowBaseline = glyph.image.baselineOffsetFromBottom ?? 0.0
        let scale = image.scale
        let origin = CGPoint(x: ((rect.midX - size.width / 2.0) * scale).rounded() / scale, y: ((baseline - size.height + belowBaseline) * scale).rounded() / scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        markLayer.contents = image.cgImage
        markLayer.contentsScale = scale
        markLayer.frame = CGRect(origin: origin, size: size)
        CATransaction.commit()
        return node
    })
}
#endif
