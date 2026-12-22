import Cocoa
import Svg
import LoomAppKit; import Colors; import FoundationUtils

public let premiumGradient = [NSColor(rgb: 0x6B93FF), NSColor(rgb: 0x976FFF), NSColor(rgb: 0xE46ACE)]

public enum ThemeIconPlacement {
    case fill
    case focused(CGSize? = nil)
    case pixelCentered
    case inset(CGFloat)
}

public enum ThemeShapeFill {
    case none
    case circle(NSColor, inset: CGFloat = 0, clipRound: Bool = false, cutout: CGImage? = nil)
    case strokedCircle(NSColor, lineWidth: CGFloat = 1.0, inset: CGFloat = 1.0)
    case concentricCircles(outer: NSColor, inner: NSColor, innerInset: CGFloat)
    case roundedRect(NSColor, radius: CGFloat)
    case rect(NSColor, inset: CGFloat)
    case gradient(colors: [NSColor], locations: [CGFloat]? = nil, cornerRadius: CGFloat? = nil, ellipseClip: Bool = false, horizontal: Bool = false, deviceRGB: Bool = false)
}

enum ThemeArtworkLayer {
    case shape(String, NSColor, copy: Bool = false)
    case clip(String)
    case mask(CGImage)
    case blend(CGBlendMode)
    case fill(CGColor)
    case clear
    case stroke(NSColor, lineWidth: CGFloat, inset: CGFloat)
    case gradient(CGGradient, cornerRadius: CGFloat?, ellipseClip: Bool, horizontal: Bool)
    case image(CGImage, CGRect)
    case imageCutout(CGImage, CGRect)
}

private final class ThemeShapeMasks {
    static let shared = ThemeShapeMasks()
    private struct Key: Hashable {
        let svg: String
        let size: CGSize
        let scale: CGFloat
    }
    private let lock = NSLock()
    private var masks: [Key: CGImage] = [:]

    func mask(_ svg: String, size: CGSize, scale: CGFloat) -> CGImage? {
        let key = Key(svg: svg, size: size, scale: scale)
        lock.lock()
        if let mask = masks[key] {
            lock.unlock()
            return mask
        }
        lock.unlock()
        guard let mask = Self.rasterize(svg, size: size, scale: scale) else { return nil }
        lock.lock()
        if masks.count > 512 {
            masks.removeAll()
        }
        masks[key] = mask
        lock.unlock()
        return mask
    }

    private static func rasterize(_ svg: String, size: CGSize, scale: CGFloat) -> CGImage? {
        let document = "<svg xmlns='http://www.w3.org/2000/svg' width=\"\(size.width)\" height=\"\(size.height)\" viewBox=\"0 0 \(size.width) \(size.height)\">\(svg)</svg>"
        let data = Data(document.utf8)
        if let image = NSImage(data: data) {
            var rect = CGRect(origin: .zero, size: size)
            if let mask = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)]) {
                return mask
            }
        }
        return drawSvgImageNano(data, CGSize(width: size.width * scale, height: size.height * scale), nil)?._cgImage
    }
}

func renderThemeArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool = false, scale: CGFloat = System.backingScale) -> CGImage {
    LoomRaster.image(in: size.bounds, scale: scale, flipped: false, space: deviceColorSpace, draw: { [canvasSize = size] ctx in
        let bounds = canvasSize.bounds
        ctx.clear(bounds)
        func beginDrawing(save: Bool = true) {
            if save { ctx.saveGState() }
            if rotated {
                ctx.translateBy(x: 0, y: canvasSize.height)
                ctx.scaleBy(x: 1, y: -1)
            }
        }
        for layer in layers {
            switch layer {
            case let .shape(svg, color, copy):
                guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale) else { continue }
                ctx.saveGState()
                ctx.clip(to: bounds, mask: mask)
                ctx.setBlendMode(copy ? .copy : .normal)
                ctx.setFillColor(color.cgColor)
                ctx.fill(bounds)
                ctx.restoreGState()
            case let .clip(svg):
                guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale) else { continue }
                ctx.clip(to: bounds, mask: mask)
            case let .mask(image):
                beginDrawing(save: false)
                ctx.clip(to: bounds, mask: image)
            case let .blend(mode):
                ctx.setBlendMode(mode)
            case let .fill(color):
                ctx.setFillColor(color)
                ctx.fill(bounds)
            case .clear:
                ctx.clear(bounds)
            case let .stroke(color, lineWidth, inset):
                beginDrawing()
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.strokeEllipse(in: bounds.insetBy(dx: inset, dy: inset))
                ctx.restoreGState()
            case let .gradient(gradient, cornerRadius, ellipseClip, horizontal):
                beginDrawing()
                if let radius = cornerRadius {
                    ctx.addPath(LoomImageOptions(radius: radius).cornerPath(in: bounds))
                } else if ellipseClip {
                    ctx.addEllipse(in: bounds)
                }
                if cornerRadius != nil || ellipseClip { ctx.clip() }
                let start = horizontal ? CGPoint(x: 0, y: canvasSize.height) : .zero
                let end = CGPoint(x: horizontal ? canvasSize.width : 0, y: canvasSize.height)
                ctx.drawLinearGradient(gradient, start: start, end: end, options: [])
                ctx.restoreGState()
            case let .image(source, frame), let .imageCutout(source, frame):
                beginDrawing()
                if case .imageCutout = layer {
                    ctx.clip(to: frame, mask: source)
                    ctx.clear(bounds)
                } else {
                    ctx.draw(source, in: frame)
                }
                ctx.restoreGState()
            }
        }
    })!
}

private func themeIconDrawRect(_ icon: CGImage, in size: CGSize, placement: ThemeIconPlacement) -> CGRect {
    switch placement {
    case .fill:
        return CGRect(origin: .zero, size: size)
    case let .focused(explicit):
        return CGRect(origin: .zero, size: size).focus(explicit ?? icon.backingSize)
    case .pixelCentered:
        let iconSize = icon.backingSize
        let x = floorToScreenPixels(System.backingScale, (size.width - iconSize.width) / 2)
        let y = floorToScreenPixels(System.backingScale, (size.height - iconSize.height) / 2)
        return CGRect(x: x, y: y, width: iconSize.width, height: iconSize.height)
    case let .inset(amount):
        return CGRect(origin: .zero, size: size).insetBy(dx: amount, dy: amount)
    }
}

public func generateShapeImage(
    _ size: CGSize,
    fill: ThemeShapeFill = .none,
    icon: CGImage? = nil,
    placement: ThemeIconPlacement = .focused(),
    rotated: Bool = false,
    scale: CGFloat = System.backingScale
) -> CGImage {
    if case .none = fill, !rotated, let icon,
       CGFloat(icon.width) == size.width * scale, CGFloat(icon.height) == size.height * scale,
       themeIconDrawRect(icon, in: size, placement: placement) == size.bounds,
       let colorSpace = icon.colorSpace, CFEqual(colorSpace, deviceColorSpace) {
        return icon
    }
    var layers = themeShapeLayers(fill, size: size)
    if let icon {
        layers.append(.image(icon, themeIconDrawRect(icon, in: size, placement: placement)))
    }
    return renderThemeArtwork(size, layers, rotated: rotated, scale: scale)
}

func warmThemeShapeMasks(_ fill: ThemeShapeFill, size: CGSize, scale: CGFloat) {
    for layer in themeShapeLayers(fill, size: size) {
        switch layer {
        case let .shape(svg, _, _), let .clip(svg):
            _ = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale)
        default:
            break
        }
    }
}

private func themeShapeLayers(_ fill: ThemeShapeFill, size: CGSize) -> [ThemeArtworkLayer] {
    let width = size.width, height = size.height
    func ellipse(_ inset: CGFloat) -> String {
        "<ellipse cx=\"\(width / 2)\" cy=\"\(height / 2)\" rx=\"\(width / 2 - inset)\" ry=\"\(height / 2 - inset)\"/>"
    }
    func rect(_ inset: CGFloat, radius: CGFloat = 0) -> String {
        "<rect x=\"\(inset)\" y=\"\(inset)\" width=\"\(width - inset * 2)\" height=\"\(height - inset * 2)\" rx=\"\(radius)\"/>"
    }
    var layers: [ThemeArtworkLayer]
    switch fill {
    case let .strokedCircle(color, lineWidth, inset):
        layers = [.stroke(color, lineWidth: lineWidth, inset: inset)]
    case let .gradient(colors, locations, cornerRadius, ellipseClip, horizontal, deviceRGB):
        let space = deviceRGB ? CGColorSpaceCreateDeviceRGB() : deviceColorSpace
        layers = []
        if let gradient = CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: locations) {
            layers.append(.gradient(gradient, cornerRadius: cornerRadius, ellipseClip: ellipseClip, horizontal: horizontal))
        }
    case .none:
        layers = []
    case let .circle(color, inset, clipRound, cutout):
        layers = clipRound ? [.clip(rect(0, radius: width / 2))] : []
        layers.append(.shape(ellipse(inset), color))
        if let cutout {
            layers.append(.imageCutout(cutout, size.bounds))
        }
    case let .concentricCircles(outer, inner, innerInset):
        layers = [.shape(ellipse(0), outer), .shape(ellipse(innerInset), inner)]
    case let .roundedRect(color, radius):
        layers = [.clip(rect(0, radius: radius)), .shape(rect(0), color)]
    case let .rect(color, inset):
        layers = inset == 0 ? [.fill(color.cgColor)] : [.shape(rect(inset), color)]
    }
    return layers
}

public func generateMaskedFillImage(_ size: CGSize, mask: CGImage, color: NSColor, rotated: Bool = false) -> CGImage {
    renderThemeArtwork(size, [.mask(mask), .fill(color.cgColor)], rotated: rotated)
}

public func generateDarkPatternMask(_ image: CGImage, intensity: CGFloat) -> CGImage {
    renderThemeArtwork(image.size, [
        .fill(NSColor.black.cgColor), .mask(image), .clear,
        .fill(NSColor.black.withAlphaComponent(1 - intensity).cgColor)
    ])
}

public func generateChatGroupToggleSelected(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    let icon = TelegramThemeHooks.shared.image(.iconCheck).precomposed(foregroundColor)
    let size = CGSize(width: icon.backingSize.width + 2, height: icon.backingSize.height + 2)
    return generateShapeImage(size, fill: .roundedRect(backgroundColor, radius: size.width / 2), icon: icon)
}

public func generateChatGroupToggleUnselected(foregroundColor: NSColor, foregroundOpacity: CGFloat, blackOpacity: CGFloat) -> CGImage {
    generateChatGroupToggleUnselected(foregroundColor: foregroundColor.withAlphaComponent(foregroundOpacity), backgroundColor: .black.withAlphaComponent(blackOpacity))
}

public func generateChatGroupToggleUnselected(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    let icon = TelegramThemeHooks.shared.image(.iconSelectionUncheck).precomposed(foregroundColor)
    return generateShapeImage(icon.backingSize, fill: .roundedRect(backgroundColor, radius: icon.backingSize.width / 2), icon: icon)
}
