import Foundation
import TelegramRust

enum PlatformJPEG {
    static func encode(width: Int, height: Int, pixels: PlatformPixels, quality: Double, tagged: Bool) -> Data? {
        guard (1 ... 65_500).contains(width), (1 ... 65_500).contains(height), width <= (16 << 20) / height,
              pixels.premultipliedRGBA.count == width * height * 4, (0 ... 1).contains(quality) else { return nil }
        let profile: Data
        if tagged {
            guard let data = PortableImageProfile.data(pixels.colorSpace) else { return nil }
            profile = data
        } else {
            profile = Data()
        }
        let raw = pixels.premultipliedRGBA
        var input = [UInt8]()
        input.reserveCapacity(32 + profile.count + raw.count)
        appendU64(&input, UInt64(bitPattern: Int64(width)))
        appendU64(&input, UInt64(bitPattern: Int64(height)))
        appendU64(&input, quality.bitPattern)
        appendU64(&input, UInt64(profile.count))
        input.append(contentsOf: profile)
        input.append(contentsOf: raw)
        return telegram_jpeg_encode(0, input, input.count).bytes.map { Data($0) }
    }

    static func appendU64(_ out: inout [UInt8], _ value: UInt64) {
        for shift in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }

    static func appendU32(_ out: inout [UInt8], _ value: UInt32) {
        for shift in 0 ..< 4 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }
}
