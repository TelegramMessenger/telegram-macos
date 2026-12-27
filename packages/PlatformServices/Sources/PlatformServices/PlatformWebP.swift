import Foundation
import TelegramRust

public enum PlatformWebP {
    public static func encode(_ image: PlatformImage, quality: Double) -> Data? {
        guard image.width > 0, image.height > 0, let pixels = image.pixels(width: image.width, height: image.height, colorSpace: .sRGB) else { return nil }
        return encode(width: image.width, height: image.height, pixels: pixels, quality: quality)
    }

    public static func encode(width: Int, height: Int, pixels: PlatformPixels, quality: Double) -> Data? {
        guard (0 ... 100).contains(quality), (1 ... 16383).contains(width), (1 ... 16383).contains(height), width <= (4 << 20) / height,
              pixels.colorSpace == .sRGB, pixels.premultipliedRGBA.count == width * height * 4 else { return nil }
        let raw = pixels.premultipliedRGBA
        var input = [UInt8]()
        input.reserveCapacity(24 + raw.count)
        appendU64(&input, UInt64(bitPattern: Int64(width)))
        appendU64(&input, UInt64(bitPattern: Int64(height)))
        appendU64(&input, quality.bitPattern)
        input.append(contentsOf: raw)
        let space: UInt64 = pixels.colorSpace == .sRGB ? 0 : 1
        return telegram_webp_encode(space, input, input.count).bytes.map(Data.init)
    }

    private static func appendU64(_ out: inout [UInt8], _ value: UInt64) {
        for shift in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }
}

enum WebPAlphaCoder {
    static func encode(_ alpha: [UInt8], width: Int, height: Int) -> [UInt8] {
        guard width >= 1, height >= 1, width <= 16383, height <= 16383 else { return [] }
        let dims = UInt64(width) | (UInt64(height) << 32)
        return telegram_webp_alpha(dims, alpha, alpha.count).bytes ?? []
    }
}

struct VP8Block {
    let entries: [Int32]

    init(_ value: (Int, Int) -> Int32) {
        var entries: [Int32] = []
        entries.reserveCapacity(16)
        for y in 0 ..< 4 {
            for x in 0 ..< 4 { entries.append(value(x, y)) }
        }
        self.entries = entries
    }
}

struct VP8Levels {
    static let zero = VP8Levels(VP8Block { _, _ in 0 })

    let values: [Int16]
    let last: Int
    let hasValues: Bool
    let detailCount: Int

    init(_ block: VP8Block) {
        var input = [UInt8]()
        input.reserveCapacity(64)
        for entry in block.entries {
            let word = UInt32(bitPattern: entry)
            for shift in 0 ..< 4 { input.append(UInt8(truncatingIfNeeded: word >> (shift * 8))) }
        }
        var output = [UInt8](repeating: 0, count: 44)
        guard telegram_webp_levels(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else {
            (values, last, hasValues, detailCount) = ([Int16](repeating: 0, count: 16), -1, false, 0)
            return
        }
        var decoded: [Int16] = []
        decoded.reserveCapacity(16)
        for index in 0 ..< 16 {
            let raw = UInt16(output[index * 2]) | UInt16(output[index * 2 + 1]) << 8
            decoded.append(Int16(bitPattern: raw))
        }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(output[offset]) | UInt32(output[offset + 1]) << 8 | UInt32(output[offset + 2]) << 16 | UInt32(output[offset + 3]) << 24
        }
        values = decoded
        last = Int(Int32(bitPattern: u32(32)))
        hasValues = u32(36) != 0
        detailCount = Int(u32(40))
    }
}
