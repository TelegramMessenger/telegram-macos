import Foundation

public extension DecodedImage {
    func png() -> Data {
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
        file.appendChunk("IDAT", PNGStore.zlib(raw))
        file.appendChunk("IEND", [])
        return Data(file)
    }
}

enum PNGStore {
    static let crcTable: [UInt32] = (0 ..< 256).map { index in
        (0 ..< 8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    static func crc(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(UInt32.max) { crcTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    static func zlib(_ raw: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [0x78, 0x01]
        output.reserveCapacity(raw.count + raw.count / 65535 * 5 + 16)
        var start = 0
        repeat {
            let end = min(raw.count, start + 65535), length = end - start
            output.append(end == raw.count ? 1 : 0)
            output += [UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8((~length >> 8) & 0xFF)]
            output += raw[start ..< end]
            start = end
        } while start < raw.count
        var a: UInt32 = 1, b: UInt32 = 0
        for (index, byte) in raw.enumerated() {
            a += UInt32(byte)
            b += a
            if index % 5552 == 5551 {
                a %= 65521
                b %= 65521
            }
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
        let tagged = Array(type.utf8) + body
        append(contentsOf: tagged)
        appendWord(PNGStore.crc(tagged))
    }
}
