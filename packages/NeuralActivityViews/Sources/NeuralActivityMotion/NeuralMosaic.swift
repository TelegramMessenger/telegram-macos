import Foundation
import TelegramRust

public struct NeuralPixels {
    public let bytes: [UInt8]
    public let width: Int
    public let height: Int

    public init?(bytes: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, bytes.count == width * height * 4 else { return nil }
        (self.bytes, self.width, self.height) = (bytes, width, height)
    }

    init?(of painter: NeuralObject, _ picture: [Double]) {
        let width = Int(picture[0]), height = Int(picture[1])
        guard let bytes = filled(width * height * 4, { telegram_neural_pixels(painter.id, [], 0, &$0, $0.count) }) else { return nil }
        self.init(bytes: bytes, width: width, height: height)
    }
}

public final class NeuralMosaic {
    public static let cutoff: Float = 1e-4

    private let painter = NeuralObject(telegram_neural_painter(0, [], 0))

    public var source: NeuralPixels? {
        didSet {
            let input = source.map { [UInt8]([Double($0.width), Double($0.height)]) + $0.bytes } ?? []
            _ = filled(0) { telegram_neural_source(painter.id, input, input.count, &$0, $0.count) }
        }
    }

    public init() {}

    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    public static func homes(size: CGSize, radius: Float, cell: Float) -> [SIMD2<Float>] {
        let input = [UInt8]([Double(size.width), Double(size.height), Double(radius), Double(cell)])
        let homes = telegram_neural_homes(0, input, input.count).bytes ?? []
        return stride(from: 0, to: homes.count, by: 8).map { SIMD2(homes.float(at: $0), homes.float(at: $0 + 4)) }
    }

    public func render(_ frame: ChatNeuralFrame, homes: [SIMD2<Float>], time: Float, settling: Float, center: SIMD2<Float>, radius: Float, cell: Float, size: CGSize, scale: CGFloat) -> NeuralPixels? {
        let place = [time, settling, center.x, center.y, radius, cell].map { Double($0) }
        var input = [UInt8]([Double(size.width), Double(size.height), Double(scale)] + place + [Double(homes.count)])
        for home in homes {
            input.append(home.x.bitPattern)
            input.append(home.y.bitPattern)
        }
        input += frame.bytes
        return filled(16) { telegram_neural_mosaic(painter.id, input, input.count, &$0, $0.count) }.flatMap { NeuralPixels(of: painter, $0.numbers) }
    }
}
