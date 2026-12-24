#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import LoomUI
import PlatformServices

func renderThemeArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool = false, scale: CGFloat = System.backingScale) -> LoomPixelImage {
    var canvas = ThemeArtworkCanvas(size: size, scale: scale, rotated: rotated)
    layers.forEach { canvas.draw($0) }
    return canvas.image
}

private extension LoomPictureDrawing {
    mutating func stencil(_ image: LoomPixelImage, in rect: CGRect) {
        clip(to: rect, mask: image)
        fill(rect, .black)
    }
}

private struct ThemeArtworkCanvas {
    enum Blend { case normal, copy, difference, erase }

    private let size: CGSize
    private let scale: CGFloat
    private let rotated: Bool
    private let width: Int
    private let height: Int
    private var pixels: [UInt8]
    private var coverage: [UInt8]?
    private var isFlipped = false
    private var blend = Blend.normal

    init(size: CGSize, scale: CGFloat, rotated: Bool) {
        let blank = LoomPictureDrawing(size: size, scale: scale)
        (self.size, self.scale, self.rotated, width, height) = (size, blank.scale, rotated, blank.pixelWidth, blank.pixelHeight)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    private var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var image: LoomPixelImage { LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)! }

    mutating func draw(_ layer: ThemeArtworkLayer) {
        switch layer {
        case let .shape(svg, color, copy):
            guard let mask = shapeMask(svg) else { return }
            composite(picture { $0.fill($0.bounds, color.cgColor) }, copy ? .copy : .normal, mask: mask)
        case let .clip(svg):
            if let mask = shapeMask(svg) { clip(mask) }
        case let .mask(image):
            if rotated { isFlipped.toggle() }
            clip(alpha(of: picture { $0.stencil(image, in: $0.bounds) }))
        case .difference:
            blend = .difference
        case let .fill(color):
            composite(picture { $0.fill($0.bounds, color) }, blend)
        case .clear:
            composite(picture { $0.fill($0.bounds, .black) }, .erase)
        case let .stroke(color, lineWidth, inset):
            let outer = alpha(of: picture { $0.fillEllipse(bounds.insetBy(dx: inset - lineWidth / 2, dy: inset - lineWidth / 2), .black) })
            let inner = alpha(of: picture { $0.fillEllipse(bounds.insetBy(dx: inset + lineWidth / 2, dy: inset + lineWidth / 2), .black) })
            composite(picture { $0.fill($0.bounds, color.cgColor) }, blend, mask: zip(outer, inner).map { Self.product($0, 255 - $1) })
        case let .gradient(colors, cornerRadius):
            let mask = cornerRadius.flatMap { shapeMask("<rect width=\"\(size.width)\" height=\"\(size.height)\" rx=\"\($0)\"/>") }
            let start = CGPoint(x: 0, y: cornerRadius == nil ? 0 : size.height), end = CGPoint(x: cornerRadius == nil ? 0 : size.width, y: size.height)
            composite(picture(flipped: isFlipped != rotated) { $0.fillGradient(colors.map(\.cgColor), from: start, to: end) }, blend, mask: mask)
        case let .image(source, frame):
            composite(picture(flipped: isFlipped != rotated) { $0.draw(source, in: frame) }, blend)
        case let .imageCutout(source, frame):
            composite(picture(flipped: isFlipped != rotated) { $0.stencil(source, in: frame) }, .erase)
        }
    }

    private func picture(flipped: Bool? = nil, _ draw: (inout LoomPictureDrawing) -> Void) -> LoomPixelImage? {
        var drawing = LoomPictureDrawing(size: size, scale: scale)
        if flipped ?? isFlipped { drawing.mirror(vertically: true) }
        draw(&drawing)
        return drawing.image()
    }

    private func shapeMask(_ svg: String) -> [UInt8]? {
        ThemeShapeMasks.shared.mask(svg, size: size, scale: scale).map { mask in alpha(of: picture { $0.draw(mask, in: $0.bounds) }) }
    }

    private func alpha(of image: LoomPixelImage?) -> [UInt8] {
        guard let image, image.width == width, image.height == height else { return [UInt8](repeating: 0, count: width * height) }
        return (0 ..< height).flatMap { row in (0 ..< width).map { image.pixels[row * image.bytesPerRow + $0 * 4 + 3] } }
    }

    private mutating func clip(_ mask: [UInt8]) {
        coverage = coverage.map { zip($0, mask).map(Self.product) } ?? mask
    }

    private mutating func composite(_ source: LoomPixelImage?, _ blend: Blend, mask: [UInt8]? = nil) {
        guard let source, source.width == width, source.height == height else { return }
        for row in 0 ..< height {
            for column in 0 ..< width {
                let place = row * width + column
                let covered = Self.product(coverage?[place] ?? 255, mask?[place] ?? 255)
                guard covered > 0 else { continue }
                let from = row * source.bytesPerRow + column * 4, to = place * 4
                let sourceAlpha = Self.product(source.pixels[from + 3], covered), alpha = pixels[to + 3]
                for channel in 0 ..< 4 {
                    let ink = Self.product(source.pixels[from + channel], covered), paper = pixels[to + channel]
                    pixels[to + channel] = switch blend {
                    case .normal: Self.sum(ink, Self.product(paper, 255 - sourceAlpha))
                    case .copy: Self.sum(ink, Self.product(paper, 255 - covered))
                    case .erase: Self.product(paper, 255 - sourceAlpha)
                    case .difference where channel == 3: Self.sum(ink, Self.product(paper, 255 - sourceAlpha))
                    case .difference: Self.difference(ink, paper, min(Self.product(ink, alpha), Self.product(paper, sourceAlpha)))
                    }
                }
            }
        }
    }

    private static func product(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 { UInt8((Int(lhs) * Int(rhs) + 127) / 255) }
    private static func sum(_ lhs: UInt8, _ rhs: UInt8) -> UInt8 { UInt8(min(255, Int(lhs) + Int(rhs))) }
    private static func difference(_ ink: UInt8, _ paper: UInt8, _ shared: UInt8) -> UInt8 { UInt8(max(0, min(255, Int(ink) + Int(paper) - 2 * Int(shared)))) }
}
#endif
