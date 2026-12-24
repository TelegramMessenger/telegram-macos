#if canImport(CoreGraphics)
import LoomCore
import LoomUI
import NeuralActivityMotion
import PlatformMac
import PlatformServices

struct ChatNeuralTint {
    let components: SIMD4<Float>
    let space: LoomColorSpace
    let srgb: SIMD4<Float>

    init(_ color: LoomColor, space: LoomColorSpace) {
        func rgba(in space: LoomColorSpace) -> SIMD4<Float>? {
            guard let values = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, values.count == 4 else { return nil }
            return SIMD4(Float(values[0]), Float(values[1]), Float(values[2]), Float(values[3]))
        }
        srgb = rgba(in: LoomRasterSpace.sRGB) ?? SIMD4(0, 0, 0, 1)
        if space.model == .rgb, space != LoomRasterSpace.sRGB, let converted = rgba(in: space) {
            components = converted
            self.space = space
        } else {
            components = srgb
            self.space = LoomRasterSpace.sRGB
        }
    }
}

enum ChatNeuralBitmap {
    static let sRGB = LoomRasterSpace.sRGB

    static func isRGB(_ space: LoomColorSpace) -> Bool { space.model == .rgb }

    static func mask(_ glyph: LoomPixelImage, rect: CGRect, pixelSize: CGSize, scale: CGFloat) -> ChatNeuralMask? {
        guard let (width, height) = canvas(pixelSize, rect: rect, scale: scale) else { return nil }
        let target = CGRect(x: rect.minX, y: CGFloat(height) / scale - rect.maxY, width: rect.width, height: rect.height)
        guard let gray = LoomColorSpace(name: LoomColorSpace.linearGray) else { return nil }
        return MacPlatform.rasterRows(of: glyph, in: target, width: width, height: height, channels: 1, scale: scale, space: gray, alpha: .alphaOnly).flatMap {
            ChatNeuralMask(width: width, height: height, bytes: $0)
        }
    }

    static func pixels(of image: LoomPixelImage, space: LoomColorSpace) -> NeuralPixels? {
        PlatformImage(image).pixels(width: image.width, height: image.height, colorSpace: PlatformColorSpace(space)).flatMap {
            NeuralPixels(bytes: Array($0.premultipliedRGBA), width: image.width, height: image.height)
        }
    }

    static func image(_ pixels: NeuralPixels, space: LoomColorSpace) -> LoomPixelImage? {
        LoomBitmap.image(pixels.bytes, width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, space: space)
    }
}
#endif
