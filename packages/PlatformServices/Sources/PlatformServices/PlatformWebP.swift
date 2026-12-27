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
        return telegram_webp_encode(space, input, input.count).bytes.map { Data($0) }
    }

    private static func appendU64(_ out: inout [UInt8], _ value: UInt64) {
        for shift in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }
}
