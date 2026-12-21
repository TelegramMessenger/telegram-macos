import Cocoa
import CoreText
import LoomUI

enum EditImageCanvasBadgeStyle: Codable {
    case white
    case black
    case transparent
    case custom

    func next(customColor: EditImageCanvasColor?) -> Self {
        switch self {
        case .white: return .black
        case .black: return .transparent
        case .transparent: return customColor == nil ? .white : .custom
        case .custom: return .white
        }
    }

    func foreground(customColor: EditImageCanvasColor?, light: NSColor = .black, dark: NSColor = .white) -> CGColor {
        switch self {
        case .white: return light.cgColor
        case .black: return dark.cgColor
        case .transparent: return NSColor.white.cgColor
        case .custom:
            return (customColor ?? .white).lightness > 0.705 ? NSColor.black.cgColor : NSColor.white.cgColor
        }
    }

    func background(customColor: EditImageCanvasColor?) -> CGColor {
        switch self {
        case .white: return NSColor.white.cgColor
        case .black: return NSColor.black.cgColor
        case .transparent: return NSColor.black.withAlphaComponent(0.2).cgColor
        case .custom: return (customColor ?? .white).cgColor
        }
    }
}

protocol EditImageCanvasBadgeAppearance {
    var style: EditImageCanvasBadgeStyle { get set }
    var customColor: EditImageCanvasColor? { get set }
}

extension EditImageCanvasBadgeAppearance {
    var color: EditImageCanvasColor {
        get { customColor ?? .white }
        set {
            customColor = newValue == .white ? nil : newValue
            style = customColor == nil ? .white : .custom
        }
    }

    mutating func cycleStyle() {
        style = style.next(customColor: customColor)
    }
}

extension CGContext {
    func drawCanvasBadgeLine(_ line: CTLine, at position: CGPoint) {
        saveGState()
        translateBy(x: position.x, y: position.y)
        scaleBy(x: 1, y: -1)
        textMatrix = .identity
        textPosition = .zero
        CTLineDraw(line, self)
        restoreGState()
    }

    func fillCanvasBadge(_ rect: CGRect, radius: CGFloat, color: CGColor) {
        setFillColor(color)
        addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        fillPath()
    }
}

struct EditImageCanvasBadge {
    let title: String
    let fontLength: Int
    let flag: String?
    let textColor: CGColor
    let backgroundColor: CGColor

    struct Layout {
        let size: CGSize
        let radius: CGFloat
        let iconSize: CGFloat
        let iconOffset: CGFloat
        let line: CTLine
        let textOffset: CGFloat
        let baseline: CGFloat
    }

    func layout(referenceSize: CGSize) -> Layout {
        let side = max(referenceSize.width, referenceSize.height)
        let minFontSize = max(10, side * 0.025)
        let maxFontSize = max(10, side * 0.25)
        let textFontSize = max(0.01, 0.07 - CGFloat(max(0, fontLength - 10)) / 100)
        let fontSize = minFontSize + (maxFontSize - minFontSize) * textFontSize
        let height = ceil(fontSize * 1.33)
        let iconSize = min(side * (flag == nil ? 76 : 80) / 1920, height * (flag == nil ? 0.6 : 0.7))
        let iconOffset = iconSize * (flag == nil ? 0.3 : 0.2)
        let textOffset = iconOffset + iconSize + fontSize * 0.18
        let trailing = fontSize * 0.25
        let available = max(1, referenceSize.width * 0.88 - textOffset - trailing)
        let fitted = LoomCoreTextBackend.fittedLine(title.localizedUppercase, font: .systemFont(ofSize: fontSize, weight: .semibold), ink: textColor, kern: -side * 3.5 / 1920, width: available)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CTLineGetTypographicBounds(fitted, &ascent, &descent, nil)
        return Layout(size: CGSize(width: ceil(textOffset + textWidth + trailing), height: height), radius: height * 0.2,
                      iconSize: iconSize, iconOffset: iconOffset, line: fitted, textOffset: textOffset, baseline: (ascent - descent) / 2)
    }

    func draw(in context: CGContext, referenceSize: CGSize, icon image: NSImage, colors: [CGColor]) {
        let layout = layout(referenceSize: referenceSize)
        let rect = CGRect(x: -layout.size.width / 2, y: -layout.size.height / 2, width: layout.size.width, height: layout.size.height)
        context.fillCanvasBadge(rect, radius: layout.radius, color: backgroundColor)
        let icon = CGRect(x: rect.minX + layout.iconOffset, y: -layout.iconSize / 2, width: layout.iconSize, height: layout.iconSize)
        if let flag {
            let line = LoomCoreTextBackend.line(flag, font: CTFontCreateWithName("AppleColorEmoji" as CFString, icon.height * 0.87, nil) as NSFont)
            context.drawCanvasBadgeLine(line, at: CGPoint(x: icon.minX, y: icon.maxY - icon.height * 0.17))
        } else if let mask = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let color = colors.first {
            let bounds = CGRect(origin: .zero, size: icon.size)
            context.saveGState()
            context.translateBy(x: icon.minX, y: icon.maxY)
            context.scaleBy(x: 1, y: -1)
            context.clip(to: bounds, mask: mask)
            if colors.count > 1, let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                                           colors: colors as CFArray, locations: nil) {
                context.drawLinearGradient(gradient, start: CGPoint(x: icon.width, y: icon.height), end: .zero, options: [])
            } else {
                context.setFillColor(color)
                context.fill(bounds)
            }
            context.restoreGState()
        }
        context.drawCanvasBadgeLine(layout.line, at: CGPoint(x: rect.minX + layout.textOffset, y: layout.baseline))
    }
}
