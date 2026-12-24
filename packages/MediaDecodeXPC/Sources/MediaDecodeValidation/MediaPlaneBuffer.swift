import Foundation

public final class MediaPlaneBuffer {
    public enum Format: UInt32 {
        case bgra = 0x42475241
        case videoRange = 0x34323076
        case fullRange = 0x34323066
        case videoRangeAlpha = 0x76306138
    }

    public struct Color: Equatable {
        public var matrix: Int64
        public var primaries: Int64
        public var transfer: Int64
        public init(matrix: Int64 = 0, primaries: Int64 = 0, transfer: Int64 = 0) { (self.matrix, self.primaries, self.transfer) = (matrix, primaries, transfer) }
    }

    public let format: Format
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]
    public var color = Color()
    public var sourceSize: CGSize?
    public var lease: AnyObject?

    private static func layout(_ format: Format, _ width: Int, _ height: Int) -> (chroma: Int, chromaRow: Int, alpha: Int, count: Int) {
        guard format != .bgra else { return (0, 0, 0, width * height * 4) }
        let luma = width * height, row = (width + 1) / 2 * 2, chroma = row * ((height + 1) / 2)
        return (luma, row, luma + chroma, luma + chroma + (format == .videoRangeAlpha ? luma : 0))
    }

    public static func byteCount(_ format: Format, width: Int, height: Int) -> Int { layout(format, width, height).count }

    public init?(format: Format, width: Int, height: Int, bytes: [UInt8]) {
        guard MediaDecodeLimits.validDimensions(width: width, height: height), bytes.count == Self.byteCount(format, width: width, height: height) else { return nil }
        (self.format, self.width, self.height, self.bytes) = (format, width, height, bytes)
    }

    public func bgra(premultiplied: Bool = true) -> [UInt8] {
        guard format != .bgra else { return bytes }
        let plan = Self.layout(format, width, height)
        let red = color.matrix == 2 ? 1.5748 : color.matrix == 3 ? 1.4746 : 1.402
        let blue = color.matrix == 2 ? 1.8556 : color.matrix == 3 ? 1.8814 : 1.772
        let weights = color.matrix == 2 ? (0.2126, 0.0722) : color.matrix == 3 ? (0.2627, 0.0593) : (0.299, 0.114)
        let green = 1 - weights.0 - weights.1
        let gain = format == .fullRange ? (luma: 1.0, chroma: 1.0, base: 0.0) : (luma: 255.0 / 219, chroma: 255.0 / 224, base: 16.0)
        func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
        let scale = fixed(gain.luma), base = Int(gain.base)
        let factors = (red: fixed(red * gain.chroma), greenRed: fixed(red * weights.0 / green * gain.chroma), greenBlue: fixed(blue * weights.1 / green * gain.chroma), blue: fixed(blue * gain.chroma))
        func byte(_ value: Int) -> Int { min(255, max(0, (value + 32768) >> 16)) }
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< height {
            let chromaRow = plan.chroma + y / 2 * plan.chromaRow
            for x in 0 ..< width {
                let luma = (Int(bytes[y * width + x]) - base) * scale, chroma = chromaRow + x / 2 * 2
                let cb = Int(bytes[chroma]) - 128, cr = Int(bytes[chroma + 1]) - 128, target = (y * width + x) * 4
                var pixel = (byte(luma + cb * factors.blue), byte(luma - cb * factors.greenBlue - cr * factors.greenRed), byte(luma + cr * factors.red))
                if format == .videoRangeAlpha {
                    let alpha = Int(bytes[plan.alpha + y * width + x])
                    result[target + 3] = UInt8(alpha)
                    func adjusted(_ value: Int) -> Int { premultiplied ? (value * alpha + 127) / 255 : alpha == 0 ? 0 : min(255, (value * 255 + alpha / 2) / alpha) }
                    pixel = (adjusted(pixel.0), adjusted(pixel.1), adjusted(pixel.2))
                }
                (result[target], result[target + 1], result[target + 2]) = (UInt8(pixel.0), UInt8(pixel.1), UInt8(pixel.2))
            }
        }
        return result
    }
}
