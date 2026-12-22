import Cocoa
import CoreText
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme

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

final class EditImageCanvasBadgePlan {
    private struct Artwork {
        let ink: LoomContextInk
        let state: [String: Value]
        let icon: CGImage?
    }

    private static let recent = Atomic(value: [(key: [Value], plan: EditImageCanvasBadgePlan)]())
    let size: CGSize
    let radius: CGFloat
    let unit: CGFloat
    private let plan: LoomRecord
    private let artwork = Atomic<Artwork?>(value: nil)

    private static var document: Document {
        guard let document = LoomArtwork.document("imagecanvas.badge", bundle: .module) else { preconditionFailure("Missing badge document") }
        return document
    }

    static func measure(_ handler: String, _ arguments: [Value], referenceSize: CGSize) -> EditImageCanvasBadgePlan {
        let reference: Value = [.double(referenceSize.width), .double(referenceSize.height)]
        let key = [.string(handler), reference] + arguments
        if let known = recent.with({ $0.first(where: { $0.key == key })?.plan }) { return known }
        let runtime = LoomRuntime(document: document, libraries: .standard, trust: .app)
        guard runtime.handle(handler, arguments + [reference]), case let .record(record) = runtime.value(of: "plan") else { preconditionFailure("Missing badge plan") }
        let plan = EditImageCanvasBadgePlan(record)
        _ = recent.modify { Array($0.suffix(15)) + [(key, plan)] }
        return plan
    }

    private init(_ plan: LoomRecord) {
        self.plan = plan
        size = CGSize(width: plan.dimension("width"), height: plan.dimension("height"))
        unit = plan.dimension("unit")
        radius = plan.dimension("r") * unit
    }

    func ink(_ appearance: EditImageCanvasBadgeAppearance, icon: CGImage?) -> LoomContextInk {
        let state: [String: Value] = ["plan": .record(plan), "style": .string(String(describing: appearance.style)), "image": .string(icon == nil ? "" : "icon"),
            "ink": .string("#" + appearance.color.hexString), "alpha": .double(appearance.color.alpha), "lightness": .double(appearance.color.lightness)]
        if let known = artwork.with({ $0 }), known.state == state, known.icon === icon { return known.ink }
        let ink = LoomContextInk(document: Self.document, trust: .app)
        ink.prepare(state: state, size: CGSize(width: plan.dimension("w"), height: plan.dimension("h")), theme: .light, images: icon.map { ["icon": $0] } ?? [:])
        _ = artwork.swap(Artwork(ink: ink, state: state, icon: icon))
        return ink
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
        let iconSize = min(side * 76 / 1920, height * 0.6)
        let iconOffset = iconSize * 0.3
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

    func draw(in context: CGContext, referenceSize: CGSize, icon image: NSImage, color: CGColor) {
        let layout = layout(referenceSize: referenceSize)
        let rect = CGRect(x: -layout.size.width / 2, y: -layout.size.height / 2, width: layout.size.width, height: layout.size.height)
        context.fillCanvasBadge(rect, radius: layout.radius, color: backgroundColor)
        let icon = CGRect(x: rect.minX + layout.iconOffset, y: -layout.iconSize / 2, width: layout.iconSize, height: layout.iconSize)
        if let mask = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let bounds = CGRect(origin: .zero, size: icon.size)
            context.saveGState()
            context.translateBy(x: icon.minX, y: icon.maxY)
            context.scaleBy(x: 1, y: -1)
            context.clip(to: bounds, mask: mask)
            context.setFillColor(color)
            context.fill(bounds)
            context.restoreGState()
        }
        context.drawCanvasBadgeLine(layout.line, at: CGPoint(x: rect.minX + layout.textOffset, y: layout.baseline))
    }
}
