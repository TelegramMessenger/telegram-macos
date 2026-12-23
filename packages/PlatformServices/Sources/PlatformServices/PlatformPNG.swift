import Foundation

public enum PlatformPNG {
    public static func notification(_ image: PlatformImage) -> Data? {
        let side = 96
        guard image.width > 0, image.height > 0 else { return nil }
        let scale = min(1, Double(side) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded())), height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let pixels = image.pixels(width: width, height: height, colorSpace: .sRGB) ?? image.pixels(width: width, height: height) else { return nil }
        return encode(width: width, height: height, premultipliedRGBA: [UInt8](pixels.premultipliedRGBA))
    }

    public static func encode(width: Int, height: Int, premultipliedRGBA pixels: [UInt8]) -> Data? {
        guard width > 0, height > 0, width <= (16 << 20) / height, pixels.count == width * height * 4 else { return nil }
        let rowBytes = width * 4
        var raw = [UInt8]()
        raw.reserveCapacity((rowBytes + 1) * height)
        for row in 0 ..< height {
            raw.append(0)
            let start = row * rowBytes
            for index in stride(from: start, to: start + rowBytes, by: 4) {
                let alpha = Int(pixels[index + 3])
                for channel in 0 ..< 3 {
                    let value = Int(pixels[index + channel])
                    raw.append(alpha == 0 ? 0 : alpha == 255 ? UInt8(value) : UInt8(min(255, (value * 255 + alpha / 2) / alpha)))
                }
                raw.append(UInt8(alpha))
            }
        }
        var header = [UInt8]()
        header.appendWord(UInt32(width))
        header.appendWord(UInt32(height))
        header += [8, 6, 0, 0, 0]
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file.appendChunk("IHDR", header)
        file.appendChunk("IDAT", zlib(raw))
        file.appendChunk("IEND", [])
        return Data(file)
    }

    fileprivate static let crcTable: [UInt32] = (0 ..< 256).map { index in
        (0 ..< 8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    private static func zlib(_ raw: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [0x78, 0x01]
        output.reserveCapacity(raw.count + raw.count / 65535 * 5 + 16)
        for start in stride(from: 0, to: raw.count, by: 65535) {
            let end = min(raw.count, start + 65535), length = end - start
            output.append(end == raw.count ? 1 : 0)
            output += [UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8((~length >> 8) & 0xFF)]
            output += raw[start ..< end]
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for (index, byte) in raw.enumerated() {
            a += UInt32(byte)
            b += a
            if index % 5552 == 5551 { (a, b) = (a % 65521, b % 65521) }
        }
        output.appendWord(((b % 65521) << 16) | (a % 65521))
        return output
    }
}

private extension Array where Element == UInt8 {
    mutating func appendWord(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    mutating func appendChunk(_ type: String, _ body: [UInt8]) {
        appendWord(UInt32(body.count))
        reserveCapacity(count + type.utf8.count + body.count + 4)
        var crc = UInt32.max
        for byte in type.utf8 {
            append(byte)
            crc = PlatformPNG.crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        append(contentsOf: body)
        for byte in body {
            crc = PlatformPNG.crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        appendWord(~crc)
    }
}
