import Cocoa
import CoreText
import LoomCore
import LoomAppKit; import Colors
import LoomUI

public struct EditImageCanvasWeather: Codable, Equatable, EditImageCanvasBadgeAppearance {
    public let emoji: String
    public let temperature: Double
    var style: EditImageCanvasBadgeStyle = .white
    var customColor: EditImageCanvasColor?
    var artwork: EditImageCanvasEntity.Sticker?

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
        let textOffset = leftInset + iconSize + height * 0.205
        let line = LoomCoreTextBackend.line(LoomLocaleFormatters.temperature(temperature).localizedUppercase, font: .monospacedDigitSystemFont(ofSize: height * 0.69, weight: .semibold),
                                            ink: style.foreground(customColor: customColor), kern: -height / 38)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = ceil(textOffset + CTLineGetTypographicBounds(line, &ascent, &descent, nil) + rightInset)
        return Layout(size: CGSize(width: width, height: height), radius: height * 0.17, line: line,
            textOrigin: CGPoint(x: textOffset - width / 2, y: (ascent - descent) / 2),
            iconFrame: CGRect(x: height * 0.5 + leftInset - width / 2 - iconSize / 2, y: -iconSize / 2, width: iconSize, height: iconSize))
    }

    func draw(in context: CGContext, referenceSize: CGSize, stickerFrame: CGImage?) {
        let layout = layout(referenceSize: referenceSize)
        let frame = CGRect(x: -layout.size.width / 2, y: -layout.size.height / 2, width: layout.size.width, height: layout.size.height)
        context.fillCanvasBadge(frame, radius: layout.radius, color: style.background(customColor: customColor))
        if let image = stickerFrame ?? artwork?.image {
            editImageCanvasDrawUpright(image, in: layout.iconFrame, context: context)
        } else {
            let font = CTFontCreateWithName("AppleColorEmoji" as CFString, layout.iconFrame.height * 0.9, nil)
            let emojiLine = LoomCoreTextBackend.line(emoji, font: font as NSFont)
            let bounds = CTLineGetBoundsWithOptions(emojiLine, .useGlyphPathBounds)
            context.drawCanvasBadgeLine(emojiLine, at: CGPoint(x: layout.iconFrame.midX - bounds.midX, y: layout.iconFrame.midY + bounds.midY))
        }
        context.drawCanvasBadgeLine(layout.line, at: layout.textOrigin)
    }
}
