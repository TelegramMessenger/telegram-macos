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

public enum NeuralMosaic {
    public static let cutoff: Float = 1e-4

    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}
