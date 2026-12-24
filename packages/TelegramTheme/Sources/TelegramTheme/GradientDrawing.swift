import Foundation
import LoomCore; import LoomUI; import PlatformServices; import Colors; import FoundationUtils

public let premiumGradient = [PlatformColor(rgb: 0x6B93FF), PlatformColor(rgb: 0x976FFF), PlatformColor(rgb: 0xE46ACE)]

public enum ThemeIconPlacement {
    case fill
    case focused(CGSize? = nil)
    case pixelCentered
    case inset(CGFloat)
}

public enum ThemeShapeFill {
    case none
    case circle(PlatformColor, inset: CGFloat = 0, clipRound: Bool = false, cutout: LoomPixelImage? = nil)
    case strokedCircle(PlatformColor, lineWidth: CGFloat = 1.0, inset: CGFloat = 1.0)
    case roundedRect(PlatformColor, radius: CGFloat)
    case rect(PlatformColor, inset: CGFloat)
    case gradient(colors: [PlatformColor], cornerRadius: CGFloat)
}

enum ThemeArtworkLayer {
    case shape(String, PlatformColor, copy: Bool = false)
    case clip(String)
    case mask(LoomPixelImage)
    case difference
    case fill(LoomColor)
    case clear
    case stroke(PlatformColor, lineWidth: CGFloat, inset: CGFloat)
    case gradient([PlatformColor], cornerRadius: CGFloat? = nil)
    case image(LoomPixelImage, CGRect)
    case imageCutout(LoomPixelImage, CGRect)
}

final class ThemeShapeMasks {
    static let shared = ThemeShapeMasks()
    private struct Key: Hashable {
        let svg: String
        let size: CGSize
        let scale: CGFloat
    }
    private let lock = NSLock()
    private var masks: [Key: LoomPixelImage] = [:]

    func mask(_ svg: String, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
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

    private static func rasterize(_ svg: String, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        let document = "<svg xmlns='http://www.w3.org/2000/svg' width=\"\(size.width)\" height=\"\(size.height)\" viewBox=\"0 0 \(size.width) \(size.height)\">\(svg)</svg>"
        let data = Data(document.utf8)
        return LoomImage(data: data)?.cgImage(scale: scale, size: size)
            ?? themeVectorPixels(data, CGSize(width: size.width * scale, height: size.height * scale))
    }
}

#if canImport(CoreGraphics)
func renderThemeArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool = false, scale: CGFloat = System.backingScale) -> LoomPixelImage {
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
            case .difference:
                ctx.setBlendMode(.difference)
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
            case let .gradient(colors, cornerRadius):
                beginDrawing()
                if let radius = cornerRadius {
                    ctx.addPath(LoomImageOptions(radius: radius).cornerPath(in: bounds))
                    ctx.clip()
                }
                let start = CGPoint(x: 0, y: cornerRadius == nil ? 0 : canvasSize.height)
                let end = CGPoint(x: cornerRadius == nil ? 0 : canvasSize.width, y: canvasSize.height)
                Platform.current.drawGradient(colors, from: start, to: end, in: ctx)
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
#endif

public extension LoomPixelImage {
    var rgbSpace: LoomColorSpace? {
        #if canImport(CoreGraphics)
        return colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        #else
        return deviceColorSpace
        #endif
    }
}

private func themeIconDrawRect(_ icon: LoomPixelImage, in size: CGSize, placement: ThemeIconPlacement) -> CGRect {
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
    icon: LoomPixelImage? = nil,
    placement: ThemeIconPlacement = .focused(),
    rotated: Bool = false,
    scale: CGFloat = System.backingScale
) -> LoomPixelImage {
    if case .none = fill, !rotated, let icon,
       CGFloat(icon.width) == size.width * scale, CGFloat(icon.height) == size.height * scale,
       themeIconDrawRect(icon, in: size, placement: placement) == size.bounds,
       icon.rgbSpace == deviceColorSpace {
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
    case let .gradient(colors, cornerRadius):
        layers = [.gradient(colors, cornerRadius: cornerRadius)]
    case .none:
        layers = []
    case let .circle(color, inset, clipRound, cutout):
        layers = clipRound ? [.clip(rect(0, radius: width / 2))] : []
        layers.append(.shape(ellipse(inset), color))
        if let cutout {
            layers.append(.imageCutout(cutout, size.bounds))
        }
    case let .roundedRect(color, radius):
        layers = [.clip(rect(0, radius: radius)), .shape(rect(0), color)]
    case let .rect(color, inset):
        layers = inset == 0 ? [.fill(color.cgColor)] : [.shape(rect(inset), color)]
    }
    return layers
}

public func generateMaskedFillImage(_ size: CGSize, mask: LoomPixelImage, color: PlatformColor, rotated: Bool = false) -> LoomPixelImage {
    renderThemeArtwork(size, [.mask(mask), .fill(color.cgColor)], rotated: rotated)
}

public func generateDarkPatternMask(_ image: LoomPixelImage, intensity: CGFloat) -> LoomPixelImage {
    renderThemeArtwork(image.size, [
        .fill(PlatformColor.black.cgColor), .mask(image), .clear,
        .fill(PlatformColor.black.withAlphaComponent(1 - intensity).cgColor)
    ])
}

public func generateChatGroupToggleSelected(foregroundColor: PlatformColor, backgroundColor: PlatformColor) -> LoomPixelImage {
    let icon = TelegramThemeHooks.shared.image(.iconCheck).precomposed(foregroundColor.cgColor)
    let size = CGSize(width: icon.backingSize.width + 2, height: icon.backingSize.height + 2)
    return generateShapeImage(size, fill: .roundedRect(backgroundColor, radius: size.width / 2), icon: icon)
}

public func generateChatGroupToggleUnselected(foregroundColor: PlatformColor, backgroundColor: PlatformColor) -> LoomPixelImage {
    let icon = TelegramThemeHooks.shared.image(.iconSelectionUncheck).precomposed(foregroundColor.cgColor)
    return generateShapeImage(icon.backingSize, fill: .roundedRect(backgroundColor, radius: icon.backingSize.width / 2), icon: icon)
}
