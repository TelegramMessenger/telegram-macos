#if !os(macOS)
import Foundation
import LoomCore; import LoomUI; import LoomGeometry; import PlatformServices; import Colors

struct ThemeArtworkCanvas {
    private typealias Pixel = SIMD4<Float>

    private let size: CGSize
    private let scale: CGFloat
    private var pixels: [Pixel]
    private var clip: [Float]
    private var isMirrored = false
    private var isDifference = false

    private init(size: CGSize, scale: CGFloat) {
        let blank = LoomPictureDrawing(size: size, scale: scale)
        (self.size, self.scale) = (size, scale)
        pixels = Array(repeating: .zero, count: blank.pixelWidth * blank.pixelHeight)
        clip = Array(repeating: 1, count: pixels.count)
    }

    static func image(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool = false, scale: CGFloat) -> LoomPixelImage? {
        var canvas = ThemeArtworkCanvas(size: size, scale: scale)
        for layer in layers { canvas.draw(layer, rotated: rotated) }
        return canvas.image()
    }

    private mutating func draw(_ layer: ThemeArtworkLayer, rotated: Bool) {
        let bounds = CGRect(origin: .zero, size: size), turned = isMirrored != rotated
        switch layer {
        case let .shape(svg, color, copy):
            guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale) else { return }
            compose(filled(color.cgColor), through: alpha(mask, in: bounds, mirrored: isMirrored), copy: copy)
        case let .clip(svg):
            guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale) else { return }
            narrow(to: alpha(mask, in: bounds, mirrored: isMirrored))
        case let .mask(image):
            isMirrored = turned
            narrow(to: alpha(image, in: bounds, mirrored: isMirrored))
        case .difference:
            isDifference = true
        case let .fill(color):
            compose(filled(color))
        case .clear:
            erase(clip)
        case let .stroke(color, lineWidth, inset):
            let ring = "<ellipse cx=\"\(size.width / 2)\" cy=\"\(size.height / 2)\" rx=\"\(size.width / 2 - inset)\" ry=\"\(size.height / 2 - inset)\" fill=\"none\" stroke=\"black\" stroke-width=\"\(lineWidth)\"/>"
            draw(.shape(ring, color), rotated: false)
        case let .gradient(colors, cornerRadius):
            let start = CGPoint(x: 0, y: cornerRadius == nil ? 0 : size.height)
            let end = CGPoint(x: cornerRadius == nil ? 0 : size.width, y: size.height)
            let source = rendered(mirrored: turned) { $0.fillGradient(colors.map(\.cgColor), from: start, to: end) }
            guard let cornerRadius else { return compose(source) }
            let corners = "<rect width=\"\(size.width)\" height=\"\(size.height)\" rx=\"\(cornerRadius)\"/>"
            guard let mask = ThemeShapeMasks.shared.mask(corners, size: size, scale: scale) else { return }
            compose(source, through: alpha(mask, in: bounds, mirrored: false))
        case let .image(image, frame):
            compose(rendered(mirrored: turned) { $0.draw(image, in: frame) })
        case let .imageCutout(image, frame):
            let mask = alpha(image, in: frame, mirrored: turned)
            erase(zip(clip, mask).map(*))
        }
    }

    private func rendered(mirrored: Bool, _ draw: (inout LoomPictureDrawing) -> Void) -> [Pixel] {
        var drawing = LoomPictureDrawing(size: size, scale: scale, space: deviceColorSpace)
        if mirrored { drawing.mirror(vertically: true) }
        draw(&drawing)
        var result = Array(repeating: Pixel.zero, count: pixels.count)
        _ = drawing.image { bytes, width, height, bytesPerRow in
            guard width * height == result.count else { return }
            for row in 0 ..< height {
                for column in 0 ..< width {
                    let start = row * bytesPerRow + column * 4
                    result[row * width + column] = Pixel(Float(bytes[start]), Float(bytes[start + 1]), Float(bytes[start + 2]), Float(bytes[start + 3])) / 255
                }
            }
        }
        return result
    }

    private func filled(_ color: LoomColor) -> [Pixel] {
        rendered(mirrored: false) { $0.fill($0.bounds, color) }
    }

    private func alpha(_ image: LoomPixelImage, in frame: CGRect, mirrored: Bool) -> [Float] {
        rendered(mirrored: mirrored) { $0.draw(image, in: frame) }.map(\.w)
    }

    private mutating func narrow(to mask: [Float]) {
        for index in clip.indices { clip[index] *= mask[index] }
    }

    private mutating func erase(_ coverage: [Float]) {
        for index in pixels.indices { pixels[index] *= 1 - coverage[index] }
    }

    private mutating func compose(_ source: [Pixel], through mask: [Float]? = nil, copy: Bool = false) {
        for index in pixels.indices {
            let coverage = clip[index] * (mask?[index] ?? 1)
            let color = source[index] * coverage, under = pixels[index]
            if copy {
                pixels[index] = color + under * (1 - coverage)
            } else if isDifference {
                var mixed = color + under - 2 * pointwiseMin(color * under.w, under * color.w)
                mixed.w = color.w + under.w - color.w * under.w
                pixels[index] = mixed
            } else {
                pixels[index] = color + under * (1 - color.w)
            }
        }
    }

    private func image() -> LoomPixelImage? {
        LoomPictureDrawing(size: size, scale: scale, space: deviceColorSpace).image { bytes, width, height, bytesPerRow in
            guard width * height == pixels.count else { return }
            for row in 0 ..< height {
                for column in 0 ..< width {
                    let value = (pixels[row * width + column] * 255).rounded(.toNearestOrAwayFromZero)
                    for channel in 0 ..< 4 { bytes[row * bytesPerRow + column * 4 + channel] = UInt8(max(0, min(255, value[channel]))) }
                }
            }
        }
    }
}
#endif
