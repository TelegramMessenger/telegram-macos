import Foundation

public enum PlatformWebP {
    public static func encode(_ image: PlatformImage, quality: Double) -> Data? {
        guard image.width > 0, image.height > 0, let pixels = image.pixels(width: image.width, height: image.height, colorSpace: .sRGB) else { return nil }
        return encode(width: image.width, height: image.height, pixels: pixels, quality: quality)
    }

    public static func encode(width: Int, height: Int, pixels: PlatformPixels, quality: Double) -> Data? {
        guard (0 ... 100).contains(quality), (1 ... 16383).contains(width), (1 ... 16383).contains(height), width <= (4 << 20) / height,
              pixels.colorSpace == .sRGB, pixels.premultipliedRGBA.count == width * height * 4 else { return nil }
        var straight = [UInt8](pixels.premultipliedRGBA)
        for index in stride(from: 0, to: straight.count, by: 4) {
            let alpha = Int(straight[index + 3])
            guard alpha > 0, alpha < 255 else { continue }
            for channel in index ..< index + 3 { straight[channel] = UInt8(min(255, (Int(straight[channel]) * 255 + alpha / 2) / alpha)) }
        }
        let planes = WebPPlanes(width: width, height: height, straightRGBA: straight)
        var encoder = VP8Encoder(planes: planes, quality: Float(quality))
        guard var picture = encoder.encode() else { return nil }
        if picture.count % 2 == 1 { picture.append(0) }
        guard let alpha = planes.alpha else { return file([chunk("VP8 ", picture)]) }
        let canvas = [0x10, 0, 0, 0, width - 1, (width - 1) >> 8, (width - 1) >> 16, height - 1, (height - 1) >> 8, (height - 1) >> 16]
        return file([chunk("VP8X", canvas.map { UInt8(truncatingIfNeeded: $0) }), chunk("ALPH", WebPAlphaCoder.encode(alpha, width: width, height: height)), chunk("VP8 ", picture)])
    }

    private static func chunk(_ name: String, _ content: [UInt8]) -> [UInt8] {
        Array(name.utf8) + size(content.count) + content + (content.count % 2 == 0 ? [] : [0])
    }

    private static func file(_ chunks: [[UInt8]]) -> Data {
        let content = Array("WEBP".utf8) + chunks.joined()
        return Data(Array("RIFF".utf8) + size(content.count) + content)
    }

    private static func size(_ count: Int) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) } }
}
