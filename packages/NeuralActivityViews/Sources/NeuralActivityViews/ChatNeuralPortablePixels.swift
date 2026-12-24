#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import NeuralActivityMotion

struct ChatNeuralTint {
    let components: SIMD4<Float>
    let space: LoomColorSpace
    let srgb: SIMD4<Float>

    init(_ color: LoomColor, space: LoomColorSpace) {
        srgb = SIMD4(Float(color.red), Float(color.green), Float(color.blue), Float(color.alpha))
        components = srgb
        self.space = ChatNeuralBitmap.sRGB
    }
}

enum ChatNeuralBitmap {
    static let sRGB = LoomColorSpace(name: LoomColorSpace.sRGB)!

    static func isRGB(_ space: LoomColorSpace) -> Bool { space == sRGB }

    static func mask(_ glyph: LoomPixelImage, rect: CGRect, pixelSize: CGSize, scale: CGFloat) -> ChatNeuralMask? {
        guard let canvas = canvas(pixelSize, rect: rect, scale: scale) else { return nil }
        let target = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
        let alpha = (0 ..< glyph.height).flatMap { row in (0 ..< glyph.width).map { glyph.pixels[row * glyph.bytesPerRow + $0 * 4 + 3] } }
        return ChatNeuralMask(coverage: alpha, width: glyph.width, height: glyph.height, in: target, canvas: canvas)
    }

    static func pixels(of image: LoomPixelImage, space: LoomColorSpace) -> NeuralPixels? {
        let rows = (0 ..< image.height).flatMap { image.pixels[$0 * image.bytesPerRow ..< $0 * image.bytesPerRow + image.width * 4] }
        return NeuralPixels(bytes: swapped(rows), width: image.width, height: image.height)
    }

    static func image(_ pixels: NeuralPixels, space: LoomColorSpace) -> LoomPixelImage? {
        LoomPixelImage(width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, pixels: swapped(pixels.bytes))
    }

    private static func swapped(_ bytes: [UInt8]) -> [UInt8] {
        var result = bytes
        for index in stride(from: 0, to: bytes.count, by: 4) { result.swapAt(index, index + 2) }
        return result
    }
}
#endif
