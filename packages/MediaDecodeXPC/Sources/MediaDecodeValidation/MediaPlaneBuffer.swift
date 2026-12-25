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

    var conversion: (red: Double, blue: Double, weights: (Double, Double), gain: (luma: Double, chroma: Double, base: Double)) {
        let red = color.matrix == 2 ? 1.5748 : color.matrix == 3 ? 1.4746 : 1.402
        let blue = color.matrix == 2 ? 1.8556 : color.matrix == 3 ? 1.8814 : 1.772
        let weights = color.matrix == 2 ? (0.2126, 0.0722) : color.matrix == 3 ? (0.2627, 0.0593) : (0.299, 0.114)
        let gain = format == .fullRange ? (luma: 1.0, chroma: 1.0, base: 0.0) : (luma: 255.0 / 219, chroma: 255.0 / 224, base: 16.0)
        return (red, blue, weights, gain)
    }

    public func bgra(premultiplied: Bool = true) -> [UInt8] {
        guard format != .bgra else { return bytes }
        let wide = color.primaries == 3 && format != .videoRangeAlpha ? MediaWideColor.of(transfer: color.transfer) : nil
        let bands = Self.bands(width: width, height: height, processors: ProcessInfo.processInfo.activeProcessorCount)
        func converted(_ rows: Range<Int>) -> [UInt8] { wide?.bgra(self, rows: rows) ?? matrixed(premultiplied, rows: rows) }
        guard bands.count > 1 else { return converted(0 ..< height) }
        var parts = [[UInt8]](repeating: [], count: bands.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: bands.count) { index in
            let part = converted(bands[index])
            lock.withLock { parts[index] = part }
        }
        var result: [UInt8] = []
        result.reserveCapacity(width * height * 4)
        for part in parts { result += part }
        return result
    }

    static func bands(width: Int, height: Int, processors: Int) -> [Range<Int>] {
        let count = max(1, min(processors, 8, width * height / 262_144)), pairs = (height + 1) / 2
        return (0 ..< count).map { pairs * $0 / count * 2 ..< min(height, pairs * ($0 + 1) / count * 2) }
    }

    private func matrixed(_ premultiplied: Bool, rows: Range<Int>) -> [UInt8] {
        let plan = Self.layout(format, width, height)
        let (red, blue, weights, gain) = conversion
        let green = 1 - weights.0 - weights.1
        func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
        let scale = fixed(gain.luma), offset = 32768 - Int(gain.base) * scale
        let factors = (red: fixed(red * gain.chroma), greenRed: fixed(red * weights.0 / green * gain.chroma), greenBlue: fixed(blue * weights.1 / green * gain.chroma), blue: fixed(blue * gain.chroma))
        let blends = format == .videoRangeAlpha
        var result = [UInt8](repeating: 255, count: width * rows.count * 4)
        let skipped = width * rows.lowerBound
        for y in rows {
            var chroma = plan.chroma + y / 2 * plan.chromaRow, x = y * width
            let end = x + width
            while x < end {
                let cb = Int(bytes[chroma]) - 128, cr = Int(bytes[chroma + 1]) - 128
                let blue = offset + cb * factors.blue, green = offset - cb * factors.greenBlue - cr * factors.greenRed, red = offset + cr * factors.red
                let target = (x - skipped) * 4
                Self.put(Int(bytes[x]) * scale, blue, green, red, into: &result, at: target)
                if blends { Self.blend(Int(bytes[plan.alpha + x]), premultiplied, into: &result, at: target) }
                if x + 1 < end {
                    Self.put(Int(bytes[x + 1]) * scale, blue, green, red, into: &result, at: target + 4)
                    if blends { Self.blend(Int(bytes[plan.alpha + x + 1]), premultiplied, into: &result, at: target + 4) }
                }
                x += 2
                chroma += 2
            }
        }
        return result
    }

    @inline(__always) private static func put(_ luma: Int, _ blue: Int, _ green: Int, _ red: Int, into result: inout [UInt8], at target: Int) {
        result[target] = UInt8(clamping: (luma + blue) >> 16)
        result[target + 1] = UInt8(clamping: (luma + green) >> 16)
        result[target + 2] = UInt8(clamping: (luma + red) >> 16)
    }

    @inline(__always) private static func blend(_ alpha: Int, _ premultiplied: Bool, into result: inout [UInt8], at target: Int) {
        result[target + 3] = UInt8(alpha)
        if alpha == 255 { return }
        if alpha == 0 {
            result[target] = 0
            result[target + 1] = 0
            result[target + 2] = 0
        } else if premultiplied {
            result[target] = UInt8((Int(result[target]) * alpha + 127) / 255)
            result[target + 1] = UInt8((Int(result[target + 1]) * alpha + 127) / 255)
            result[target + 2] = UInt8((Int(result[target + 2]) * alpha + 127) / 255)
        } else {
            result[target] = UInt8(clamping: (Int(result[target]) * 255 + alpha / 2) / alpha)
            result[target + 1] = UInt8(clamping: (Int(result[target + 1]) * 255 + alpha / 2) / alpha)
            result[target + 2] = UInt8(clamping: (Int(result[target + 2]) * 255 + alpha / 2) / alpha)
        }
    }
}
