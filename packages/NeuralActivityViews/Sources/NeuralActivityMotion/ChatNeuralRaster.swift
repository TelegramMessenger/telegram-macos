import Foundation
import TelegramRust

public struct ChatNeuralMask {
    public let width: Int
    public let height: Int
    let mask: NeuralObject

    public init?(width: Int, height: Int, bytes: [UInt8]) {
        self.init(coverage: bytes, width: width, height: height, in: CGRect(origin: CGPoint(), size: CGSize(width: CGFloat(width), height: CGFloat(height))), canvas: (width, height))
    }

    public init?(coverage: [UInt8], width: Int, height: Int, in target: CGRect, canvas: (width: Int, height: Int)) {
        let place = [target.origin.x, target.origin.y, target.size.width, target.size.height].map { Double($0) }
        let input = [UInt8]([Double(width), Double(height)] + place + [Double(canvas.width), Double(canvas.height)]) + coverage
        mask = NeuralObject(telegram_neural_mask(0, input, input.count))
        guard mask.id != 0 else { return nil }
        (self.width, self.height) = canvas
    }

    public func sample(_ x: Float, _ y: Float) -> Float {
        let input = [UInt8]([Double(x), Double(y)])
        return filled(8) { telegram_neural_sample(mask.id, input, input.count, &$0, $0.count) }.map { Float($0.numbers[0]) } ?? 0
    }
}

public struct NeuralRasterOutput {
    public let pixels: NeuralPixels?
    public let rect: CGRect
    public let usesSRGB: Bool
}

public final class NeuralRaster {
    private let painter = NeuralObject(telegram_neural_painter(0, [], 0))

    public init() {}

    public func render(_ frame: ChatNeuralFrame, components: SIMD4<Float>, srgb: SIMD4<Float>, size: CGSize, scale: CGFloat, mask: ChatNeuralMask?) -> NeuralRasterOutput {
        let tints = [components, srgb].flatMap { tint in tint.indices.map { Double(tint[$0]) } }
        let input = [UInt8]([Double(size.width), Double(size.height), Double(scale)] + tints + [Double(mask?.mask.id ?? 0)]) + frame.bytes
        let picture = filled(56) { telegram_neural_raster(painter.id, input, input.count, &$0, $0.count) }?.numbers ?? [Double](repeating: 0, count: 7)
        let rect = CGRect(origin: CGPoint(x: picture[3], y: picture[4]), size: CGSize(width: picture[5], height: picture[6]))
        return NeuralRasterOutput(pixels: NeuralPixels(of: painter, picture), rect: rect, usesSRGB: picture[2] == 1)
    }
}
