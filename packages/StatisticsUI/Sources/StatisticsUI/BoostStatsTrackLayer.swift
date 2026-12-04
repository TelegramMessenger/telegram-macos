import AppKit
import CoreText
import Localization
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

final class BoostStatsTrackLayer: LoomHostedLayer {
    static let make: LoomHostedLayerFactory = { element in
        let prefix = "boostStats:track:"
        let name = element.style.image
        guard name.hasPrefix(prefix), let level = Int(name.dropFirst(prefix.count)) else { return nil }
        return BoostStatsTrackLayer(level: level)
    }

    let layer = CALayer()
    private let card = CALayer()
    private let gradient = CAGradientLayer()
    private let current = LabelLayer()
    private let next = LabelLayer()
    private let level: Int
    private var textKey: TextKey?
    private var currentText = LabelVariants()
    private var nextText = LabelVariants()

    private final class LabelLayer: SimpleLayer {
        var white: Bool?
    }

    private struct TextKey: Equatable {
        let current: String
        let next: String
        let ink: NSColor
        let font: NSFont
    }

    private struct LabelVariants {
        var normal: LoomHostTextLayout?
        var white: LoomHostTextLayout?

        init() {}

        init(_ value: String, font: NSFont, ink: NSColor) {
            func shape(_ color: NSColor) -> LoomHostTextLayout? {
                let text = NSAttributedString.initialize(string: value, color: color, font: font)
                return TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)
            }
            normal = shape(ink)
            white = shape(.white)
        }
    }

    init(level: Int) {
        self.level = level
        layer.cornerRadius = 10
        if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
        layer.backgroundColor = NSColor.clear.cgColor
        layer.isOpaque = true
        card.isOpaque = true
        layer.masksToBounds = true
        card.masksToBounds = true
        gradient.masksToBounds = true
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        gradient.colors = premiumGradient.map(\.cgColor)
        layer.edgeAntialiasingMask = []
        for child in [card, gradient, next, current] {
            child.edgeAntialiasingMask = []
            layer.addSublayer(child)
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let fill = size.width * CGFloat(element.style.value)
        card.backgroundColor = theme.color(.token("card"), default: "background")
        card.frame = CGRect(x: fill, y: 0, width: size.width - fill, height: size.height)
        gradient.frame = CGRect(x: 0, y: 0, width: fill, height: size.height)

        let ink = NSColor(cgColor: theme.color(.token("text"), default: "text")) ?? .labelColor
        let key = TextKey(current: L.boost.badgeLevel(level), next: L.boost.badgeLevel(level + 1),
                          ink: ink, font: .medium(13))
        let changed = textKey != key
        if changed {
            textKey = key
            currentText = LabelVariants(key.current, font: key.font, ink: ink)
            nextText = LabelVariants(key.next, font: key.font, ink: ink)
        }
        let currentWhite = fill >= 10 + (currentText.normal?.size.width ?? 0)
        place(current, currentWhite ? currentText.white : currentText.normal,
              track: size, scale: scale, trailing: false, white: currentWhite, textChanged: changed)
        let nextWhite = fill >= size.width - 10
        place(next, nextWhite ? nextText.white : nextText.normal,
              track: size, scale: scale, trailing: true, white: nextWhite, textChanged: changed)
    }

    private func place(_ label: LabelLayer, _ text: LoomHostTextLayout?, track: CGSize, scale: CGFloat,
                       trailing: Bool, white: Bool, textChanged: Bool) {
        guard let text else {
            label.isHidden = true
            return
        }
        label.isHidden = false
        let x = trailing ? track.width - 10 - text.size.width : 10
        label.frame = CGRect(origin: CGPoint(x: x, y: round((track.height - text.size.height) / 2)), size: text.size)
        guard textChanged || label.white != white || label.contentsScale != scale else { return }
        label.white = white
        label.contentsScale = scale
        label.onDraw = { _, context in
            context.setAllowsFontSubpixelPositioning(true)
            context.setShouldSubpixelPositionFonts(true)
            context.setAllowsAntialiasing(true)
            context.setShouldAntialias(true)
            context.setAllowsFontSmoothing(scale == 1)
            context.setShouldSmoothFonts(scale == 1)
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for (line, origin) in zip(text.lines, text.origins) {
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    context.textPosition = origin
                    CTRunDraw(run, context, CFRange(location: 0, length: 0))
                }
            }
        }
        label.setNeedsDisplay()
        label.displayIfNeeded()
    }
}
