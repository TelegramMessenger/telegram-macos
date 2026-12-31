import Foundation
import LoomApp; import LoomCore
import LoomUI
import NeuralActivityMotion
import PlatformServices
#if canImport(CoreGraphics)
import PlatformMac
#endif

struct ChatNeuralTint {
    let components: SIMD4<Float>
    let space: LoomColorSpace
    let srgb: SIMD4<Float>

    init(_ color: LoomColor, space: LoomColorSpace) {
        srgb = Self.rgba(color, in: ChatNeuralBitmap.sRGB) ?? SIMD4(0, 0, 0, 1)
        if ChatNeuralBitmap.isRGB(space), space != ChatNeuralBitmap.sRGB, let converted = Self.rgba(color, in: space) {
            components = converted
            self.space = space
        } else {
            components = srgb
            self.space = ChatNeuralBitmap.sRGB
        }
    }

    private static func rgba(_ color: LoomColor, in space: LoomColorSpace) -> SIMD4<Float>? {
        #if canImport(CoreGraphics)
        guard let values = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, values.count == 4 else { return nil }
        return SIMD4(Float(values[0]), Float(values[1]), Float(values[2]), Float(values[3]))
        #else
        return SIMD4(Float(color.red), Float(color.green), Float(color.blue), Float(color.alpha))
        #endif
    }
}

enum ChatNeuralBitmap {
    static let sRGB = LoomRasterSpace.sRGB

    static func isRGB(_ space: LoomColorSpace) -> Bool {
        #if canImport(CoreGraphics)
        return space.model == .rgb
        #else
        return space == sRGB
        #endif
    }

    static func mask(_ glyph: LoomPixelImage, rect: CGRect, pixelSize: CGSize, scale: CGFloat) -> ChatNeuralMask? {
        guard let (width, height) = canvas(pixelSize, rect: rect, scale: scale) else { return nil }
        #if canImport(CoreGraphics)
        let target = CGRect(x: rect.minX, y: CGFloat(height) / scale - rect.maxY, width: rect.width, height: rect.height)
        guard let gray = LoomColorSpace(name: LoomColorSpace.linearGray) else { return nil }
        return MacPlatform.rasterRows(of: glyph, in: target, width: width, height: height, channels: 1, scale: scale, space: gray, alpha: .alphaOnly).flatMap {
            ChatNeuralMask(width: width, height: height, bytes: $0)
        }
        #else
        let target = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
        let alpha = (0 ..< glyph.height).flatMap { row in (0 ..< glyph.width).map { glyph.pixels[row * glyph.bytesPerRow + $0 * 4 + 3] } }
        return ChatNeuralMask(coverage: alpha, width: glyph.width, height: glyph.height, in: target, canvas: (width, height))
        #endif
    }

    static func pixels(of image: LoomPixelImage, space: LoomColorSpace) -> NeuralPixels? {
        #if canImport(CoreGraphics)
        return PlatformImage(image).pixels(width: image.width, height: image.height, colorSpace: PlatformColorSpace(space)).flatMap {
            NeuralPixels(bytes: Array($0.premultipliedRGBA), width: image.width, height: image.height)
        }
        #else
        let rows = (0 ..< image.height).flatMap { image.pixels[$0 * image.bytesPerRow ..< $0 * image.bytesPerRow + image.width * 4] }
        return NeuralPixels(bytes: swapped(rows), width: image.width, height: image.height)
        #endif
    }

    static func image(_ pixels: NeuralPixels, space: LoomColorSpace) -> LoomPixelImage? {
        #if canImport(CoreGraphics)
        return LoomBitmap.image(pixels.bytes, width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, space: space)
        #else
        return LoomPixelImage(width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, pixels: swapped(pixels.bytes))
        #endif
    }

    #if !canImport(CoreGraphics)
    private static func swapped(_ bytes: [UInt8]) -> [UInt8] {
        var result = bytes
        for index in stride(from: 0, to: bytes.count, by: 4) { result.swapAt(index, index + 2) }
        return result
    }
    #endif
}
