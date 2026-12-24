import Foundation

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
        guard var encoder = Encoder(width: width, height: height, byteCount: pixels.count, compressed: true) else { return nil }
        encoder.write(pixels)
        return encoder.finish()
    }

    public static func encode(width: Int, height: Int, pixels: PlatformPixels, compressed: Bool = true) -> Data? {
        let bytes = pixels.premultipliedRGBA
        guard var encoder = Encoder(width: width, height: height, byteCount: bytes.count, compressed: compressed) else { return nil }
        let bytesPerBatch = 16_384 * 4
        for start in stride(from: bytes.startIndex, to: bytes.endIndex, by: bytesPerBatch) {
            let length = min(bytesPerBatch, bytes.endIndex - start)
            encoder.write(Array(bytes[start ..< start + length]))
        }
        return encoder.finish()
    }

    private struct Encoder {
        private static let crcTable: [(UInt32, UInt32, UInt32, UInt32)] = {
            let single: [UInt32] = (0 ..< 256).map { index in
                (0 ..< 8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
            }
            func shift(_ value: UInt32) -> UInt32 { single[Int(value & 255)] ^ (value >> 8) }
            return single.map { last in
                let third = shift(last), second = shift(third)
                return (shift(second), second, third, last)
            }
        }()

        private let stride: Int
        private var row = [UInt8](), previous: [UInt8], filtered = [UInt8]()
        private var file = Data()
        private var crc = UInt32.max
        private var deflate: PlatformDeflate
        private let compressed: Bool

        init?(width: Int, height: Int, byteCount: Int, compressed: Bool) {
            guard width > 0, height > 0, width <= (16 << 20) / height, byteCount == width * height * 4 else { return nil }
            self.compressed = compressed
            deflate = PlatformDeflate(stores: !compressed)
            stride = width * 4
            previous = [UInt8](repeating: 0, count: stride)
            row.reserveCapacity(stride)
            filtered = [UInt8](repeating: 0, count: stride + 1)
            file.append(contentsOf: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            beginChunk("IHDR", length: 13)
            append(bigEndianBytes(UInt32(width)) + bigEndianBytes(UInt32(height)) + [8, 6, 0, 0, 0])
            endChunk()
            beginChunk("IDAT", length: 0)
        }

        mutating func write(_ pixels: [UInt8]) {
            var offset = 0
            while offset < pixels.count {
                let length = min(stride - row.count, pixels.count - offset)
                row.append(contentsOf: pixels[offset ..< offset + length])
                offset += length
                if row.count == stride { flushRow() }
            }
        }

        private mutating func flushRow() {
            Self.removePremultiplication(&row)
            let filter = compressed ? bestFilter() : 0
            filtered[0] = UInt8(filter)
            Self.apply(filter, row, previous, &filtered)
            deflate.write(filtered)
            append(deflate.takeOutput())
            swap(&row, &previous)
            row.removeAll(keepingCapacity: true)
        }

        private static func removePremultiplication(_ row: inout [UInt8]) {
            for index in Swift.stride(from: 0, to: row.count - 3, by: 4) where row[index + 3] < 255 {
                let alpha = Int(row[index + 3])
                for channel in index ..< index + 3 {
                    row[channel] = alpha == 0 ? 0 : UInt8(min(255, (Int(row[channel]) * 255 + alpha / 2) / alpha))
                }
            }
        }

        private static func apply(_ filter: Int, _ row: [UInt8], _ previous: [UInt8], _ filtered: inout [UInt8]) {
            let count = row.count
            precondition(previous.count == count && filtered.count == count + 1)
            for index in 0 ..< 4 { filtered[index + 1] = row[index] &- (filter == 2 || filter == 4 ? previous[index] : 0) }
            switch filter {
            case 1: for index in 4 ..< count { filtered[index + 1] = row[index] &- row[index - 4] }
            case 2: for index in 4 ..< count { filtered[index + 1] = row[index] &- previous[index] }
            case 4: for index in 4 ..< count { filtered[index + 1] = row[index] &- paeth(row[index - 4], previous[index], previous[index - 4]) }
            default: for index in 4 ..< count { filtered[index + 1] = row[index] }
            }
        }

        private func bestFilter() -> Int {
            let row = row, previous = previous
            func cost(_ byte: UInt8) -> Int { Int(min(byte, 0 &- byte)) }
            var plain = 0, left = 0, above = 0, paeth = 0
            for pixel in Swift.stride(from: 0, to: stride, by: 16) {
                for index in pixel ..< pixel + 3 {
                    let value = row[index], before = index < 4 ? 0 : row[index - 4], corner = index < 4 ? 0 : previous[index - 4]
                    plain += cost(value)
                    left += cost(value &- before)
                    above += cost(value &- previous[index])
                    paeth += cost(value &- Self.paeth(before, previous[index], corner))
                }
            }
            let best = min(plain, left, above, paeth)
            return best == plain ? 0 : best == above ? 2 : best == left ? 1 : 4
        }

        private static func paeth(_ left: UInt8, _ above: UInt8, _ corner: UInt8) -> UInt8 {
            let toLeft = abs(Int32(above) - Int32(corner)), toAbove = abs(Int32(left) - Int32(corner))
            let toCorner = abs(Int32(left) + Int32(above) - 2 * Int32(corner))
            return toLeft <= toAbove && toLeft <= toCorner ? left : toAbove <= toCorner ? above : corner
        }

        mutating func finish() -> Data {
            deflate.finish()
            append(deflate.takeOutput())
            let start = 8 + 25
            file.replaceSubrange(start ..< start + 4, with: bigEndianBytes(UInt32(file.count - start - 8)))
            endChunk()
            beginChunk("IEND", length: 0)
            endChunk()
            return file
        }

        private mutating func beginChunk(_ type: String, length: Int) {
            file.append(contentsOf: bigEndianBytes(UInt32(length)))
            crc = .max
            append(Array(type.utf8))
        }

        private mutating func append<Bytes: RandomAccessCollection>(_ bytes: Bytes) where Bytes.Index == Int, Bytes.Element == UInt8 {
            file.append(contentsOf: bytes)
            let table = Self.crcTable
            var index = bytes.startIndex
            while index <= bytes.endIndex - 4 {
                let first = table[Int(UInt8(truncatingIfNeeded: crc) ^ bytes[index])].0
                let second = table[Int(UInt8(truncatingIfNeeded: crc >> 8) ^ bytes[index + 1])].1
                let third = table[Int(UInt8(truncatingIfNeeded: crc >> 16) ^ bytes[index + 2])].2
                let last = table[Int(UInt8(crc >> 24) ^ bytes[index + 3])].3
                crc = first ^ second ^ third ^ last
                index += 4
            }
            for byte in bytes[index...] {
                crc = table[Int(UInt8(truncatingIfNeeded: crc) ^ byte)].3 ^ (crc >> 8)
            }
        }

        private mutating func endChunk() {
            file.append(contentsOf: bigEndianBytes(~crc))
        }
    }
}

private func bigEndianBytes(_ value: UInt32) -> [UInt8] {
    [UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
}
