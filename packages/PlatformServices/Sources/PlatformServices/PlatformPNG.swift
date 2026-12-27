import Foundation
import TelegramRust

public enum PlatformPNG {
    public static func notification(_ image: PlatformImage) -> Data? { encode(image, side: 96) }

    public static func encode(_ image: PlatformImage, side: Int) -> Data? {
        guard image.width > 0, image.height > 0 else { return nil }
        let scale = min(1, Double(side) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded())), height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let pixels = image.pixels(width: width, height: height, colorSpace: .sRGB) ?? image.pixels(width: width, height: height) else { return nil }
        return encode(width: width, height: height, pixels: pixels)
    }

    public static func encode(width: Int, height: Int, premultipliedRGBA pixels: [UInt8]) -> Data? {
        encodeBytes(width: width, height: height, pixels: pixels, compressed: true)
    }

    public static func encode(width: Int, height: Int, pixels: PlatformPixels, compressed: Bool = true) -> Data? {
        encodeBytes(width: width, height: height, pixels: [UInt8](pixels.premultipliedRGBA), compressed: compressed)
    }

    private static func encodeBytes(width: Int, height: Int, pixels: [UInt8], compressed: Bool) -> Data? {
        guard width > 0, height > 0, width <= (16 << 20) / height, pixels.count == width * height * 4 else { return nil }
        let id = UInt64(width) | (UInt64(height) << 25) | (compressed ? (1 << 50) : 0)
        return telegram_png_encode(id, pixels, pixels.count).bytes.map { Data($0) }
    }
}
