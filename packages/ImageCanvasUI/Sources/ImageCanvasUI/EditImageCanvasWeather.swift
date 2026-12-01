import Cocoa
import CoreText
import TGUIKit

public enum EditImageCanvasWeatherResult {
    case weather(EditImageCanvasWeather)
    case locationUnavailable
    case unavailable
}

public struct EditImageCanvasWeather: Codable, Equatable {
    public let emoji: String
    public let temperature: Double
    var style: EditImageCanvasBadgeStyle = .white
    var customColor: EditImageCanvasColor?
    var artwork: EditImageCanvasEntity.Sticker?

    public init?(emoji: String, temperature: Double, image: CGImage? = nil, animation: EditImageCanvasStickerAnimation? = nil) {
        let emoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard emoji.count == 1, emoji.unicodeScalars.contains(where: { $0.value > 0x7f && $0.properties.isEmoji }),
              temperature.isFinite, (-150...100).contains(temperature) else { return nil }
        self.emoji = emoji
        self.temperature = temperature
        if let image {
            artwork = EditImageCanvasEntity.Sticker(image: image, baseSize: CGSize(width: image.width, height: image.height),
                fileId: nil, animation: animation)
        }
    }

    public static func shortcutImage() -> NSImage {
        guard let image = editImageCanvasEmojiImage("☀️") else { return NSImage(size: CGSize(width: 24, height: 24)) }
        return NSImage(cgImage: image, size: CGSize(width: 24, height: 24))
    }

    var color: EditImageCanvasColor { customColor ?? .white }

    var mediaColor: Int32 {
        let value: UInt32
        switch style {
        case .white: value = 0xffffffff
        case .black: value = 0xff000000
        case .transparent: value = 0x51000000
        case .custom: value = color.nsColor.argb
        }
        return Int32(bitPattern: value)
    }

    mutating func cycleStyle() { style = style.next(customColor: customColor) }

    mutating func setColor(_ color: EditImageCanvasColor) {
        customColor = color == .white ? nil : color
        style = customColor == nil ? .white : .custom
    }

    struct Layout {
        let size: CGSize
        let radius: CGFloat
        let line: CTLine
        let textOrigin: CGPoint
        let iconFrame: CGRect
    }

    func layout(referenceSize: CGSize) -> Layout {
        let height = max(14, ceil(max(referenceSize.width, referenceSize.height) * 0.055))
        let leftInset = height * 0.058
        let rightInset = height * 0.2
        let iconSize = height * 0.71
        let spacing = height * 0.205
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): NSFont.monospacedDigitSystemFont(ofSize: height * 0.69, weight: .semibold),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.foreground(customColor: customColor),
            .kern: -height / 38
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: stringForTemperature(temperature).localizedUppercase, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = ceil(leftInset + iconSize + spacing + CTLineGetTypographicBounds(line, &ascent, &descent, nil) + rightInset)
        return Layout(size: CGSize(width: width, height: height), radius: height * 0.17, line: line,
            textOrigin: CGPoint(x: leftInset + iconSize + spacing - width / 2, y: (ascent - descent) / 2),
            iconFrame: CGRect(x: height * 0.5 + leftInset - width / 2 - iconSize / 2, y: -iconSize / 2, width: iconSize, height: iconSize))
    }

    func draw(in context: CGContext, referenceSize: CGSize, stickerFrame: CGImage?) {
        let layout = layout(referenceSize: referenceSize)
        let frame = CGRect(x: -layout.size.width / 2, y: -layout.size.height / 2, width: layout.size.width, height: layout.size.height)
        context.setFillColor(style.background(customColor: customColor))
        context.addPath(CGPath(roundedRect: frame, cornerWidth: layout.radius, cornerHeight: layout.radius, transform: nil))
        context.fillPath()
        if let image = stickerFrame ?? artwork?.image {
            editImageCanvasDrawUpright(image, in: layout.iconFrame, context: context)
        } else {
            let font = CTFontCreateWithName("AppleColorEmoji" as CFString, layout.iconFrame.height * 0.9, nil)
            let emojiLine = CTLineCreateWithAttributedString(NSAttributedString(string: emoji,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            let bounds = CTLineGetBoundsWithOptions(emojiLine, .useGlyphPathBounds)
            draw(emojiLine, at: CGPoint(x: layout.iconFrame.midX - bounds.midX, y: layout.iconFrame.midY + bounds.midY), in: context)
        }
        draw(layout.line, at: layout.textOrigin, in: context)
    }

    private func draw(_ line: CTLine, at position: CGPoint, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: position.x, y: position.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
