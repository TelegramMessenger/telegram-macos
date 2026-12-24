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
        private static let crcTable: [UInt32] = {
            var table: [UInt32] = (0 ..< 256).map { index in
                (0 ..< 8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
            }
            for index in 256 ..< 2048 { table.append(table[Int(table[index - 256] & 255)] ^ (table[index - 256] >> 8)) }
            return table
        }()
        private static let reciprocals: [UInt64] = [0] + (1 ... 255).map { ((1 << 24) + $0 - 1) / $0 }

        private let stride: Int
        private var row = [UInt8](), previous: [UInt8], filtered = [UInt8]()
        private var file = Data()
        private var parts = [[UInt8]](), size = 0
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
            let filteredCount = height * (stride + 1)
            if !compressed { file.reserveCapacity(filteredCount + (filteredCount + 65_534) / 65_535 * 5 + 63) }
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
            let filter = compressed ? Self.bestFilter(row, previous) : 0
            filtered[0] = UInt8(filter)
            Self.apply(filter, row, previous, &filtered)
            deflate.write(filtered)
            if deflate.hasFullSegment { appendPart(deflate.takeOutput()) }
            swap(&row, &previous)
            row.removeAll(keepingCapacity: true)
        }

        private static func removePremultiplication(_ row: inout [UInt8]) {
            var alphas = SIMD16<UInt8>(repeating: 255), end = 0
            while end + 16 <= row.count {
                alphas &= PlatformDeflate.block(row, end)
                end += 16
            }
            while end < row.count {
                alphas[3] &= row[end + 3]
                end += 4
            }
            guard min(alphas[3], alphas[7], alphas[11], alphas[15]) < 255 else { return }
            divideByAlpha(&row, reciprocals)
        }

        @inline(never)
        private static func divideByAlpha(_ row: inout [UInt8], _ reciprocals: [UInt64]) {
            let count = row.count
            precondition(reciprocals.count == 256 && count & 3 == 0)
            var index = 0
            while index < count {
                let alpha = Int(row[index &+ 3]), reciprocal = reciprocals[alpha], half = UInt64(alpha / 2)
                let red = ((UInt64(row[index]) &* 255 &+ half) &* reciprocal) >> 24
                let green = ((UInt64(row[index &+ 1]) &* 255 &+ half) &* reciprocal) >> 24
                let blue = ((UInt64(row[index &+ 2]) &* 255 &+ half) &* reciprocal) >> 24
                row[index] = UInt8(truncatingIfNeeded: min(255, red))
                row[index &+ 1] = UInt8(truncatingIfNeeded: min(255, green))
                row[index &+ 2] = UInt8(truncatingIfNeeded: min(255, blue))
                index &+= 4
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

        private static func bestFilter(_ row: [UInt8], _ previous: [UInt8]) -> Int {
            var plain = 0, left = 0, above = 0, paeth = 0
            var before = SIMD4<Int16>(), corner = before, index = 0
            while index < row.count {
                var plainSum = SIMD4<Int16>(), leftSum = plainSum, aboveSum = plainSum, paethSum = plainSum
                let end = min(row.count, index + 4080)
                while index < end {
                    let value = pixel(row, index), up = pixel(previous, index)
                    if index > 0 { (before, corner) = (pixel(row, index &- 4), pixel(previous, index &- 4)) }
                    plainSum &+= cost(value)
                    leftSum &+= cost(value &- before)
                    aboveSum &+= cost(value &- up)
                    paethSum &+= cost(value &- self.paeth(before, up, corner))
                    index &+= 16
                }
                plain += total(plainSum)
                left += total(leftSum)
                above += total(aboveSum)
                paeth += total(paethSum)
            }
            let best = min(plain, left, above, paeth)
            return best == plain ? 0 : best == above ? 2 : best == left ? 1 : 4
        }

        @inline(__always)
        private static func pixel(_ row: [UInt8], _ index: Int) -> SIMD4<Int16> {
            precondition(index >= 0 && index < row.count &- 3)
            return SIMD4(truncatingIfNeeded: SIMD4<UInt8>(row[index], row[index &+ 1], row[index &+ 2], row[index &+ 3]))
        }

        @inline(__always)
        private static func cost(_ difference: SIMD4<Int16>) -> SIMD4<Int16> {
            let size = pointwiseMax(difference, 0 &- difference)
            return pointwiseMin(size, 256 &- size)
        }

        private static func total(_ sums: SIMD4<Int16>) -> Int { Int(sums.x) + Int(sums.y) + Int(sums.z) }

        @inline(__always)
        private static func paeth(_ left: SIMD4<Int16>, _ above: SIMD4<Int16>, _ corner: SIMD4<Int16>) -> SIMD4<Int16> {
            let down = above &- corner, across = left &- corner, both = down &+ across
            let toLeft = pointwiseMax(down, 0 &- down), toAbove = pointwiseMax(across, 0 &- across), toCorner = pointwiseMax(both, 0 &- both)
            return corner.replacing(with: above, where: toAbove .<= toCorner).replacing(with: left, where: toLeft .<= pointwiseMin(toAbove, toCorner))
        }

        @inline(__always)
        private static func paeth(_ left: UInt8, _ above: UInt8, _ corner: UInt8) -> UInt8 {
            let down = Int16(above) &- Int16(corner), across = Int16(left) &- Int16(corner), both = down &+ across
            let toLeft = max(down, 0 &- down), toAbove = max(across, 0 &- across), toCorner = max(both, 0 &- both)
            let vertical = toAbove <= toCorner ? above : corner
            return toLeft <= min(toAbove, toCorner) ? left : vertical
        }

        mutating func finish() -> Data {
            deflate.finish()
            appendPart(deflate.takeOutput())
            let start = file.count - (compressed ? 0 : size)
            if compressed {
                file.reserveCapacity(start + size + 16)
                parts.reverse()
                while let part = parts.popLast() { file.append(contentsOf: part) }
            }
            file.replaceSubrange(start - 8 ..< start - 4, with: bigEndianBytes(UInt32(size)))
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

        private mutating func appendPart(_ bytes: [UInt8]) {
            size += bytes.count
            updateChecksum(bytes)
            if compressed { parts.append(bytes) } else { file.append(contentsOf: bytes) }
        }

        private mutating func append(_ bytes: [UInt8]) {
            file.append(contentsOf: bytes)
            updateChecksum(bytes)
        }

        private mutating func updateChecksum(_ bytes: [UInt8]) {
            let table = Self.crcTable
            precondition(table.count == 2048)
            var index = 0, crc = crc
            while index < bytes.count &- 7 {
                let low = crc ^ (UInt32(bytes[index]) | UInt32(bytes[index &+ 1]) << 8 | UInt32(bytes[index &+ 2]) << 16 | UInt32(bytes[index &+ 3]) << 24)
                let first = table[1792 &+ Int(low & 255)] ^ table[1536 &+ Int(low >> 8 & 255)] ^ table[1280 &+ Int(low >> 16 & 255)] ^ table[1024 &+ Int(low >> 24)]
                let second = table[768 &+ Int(bytes[index &+ 4])] ^ table[512 &+ Int(bytes[index &+ 5])] ^ table[256 &+ Int(bytes[index &+ 6])] ^ table[Int(bytes[index &+ 7])]
                crc = first ^ second
                index &+= 8
            }
            while index < bytes.count {
                crc = table[Int(UInt8(truncatingIfNeeded: crc) ^ bytes[index])] ^ (crc >> 8)
                index += 1
            }
            self.crc = crc
        }

        private mutating func endChunk() {
            file.append(contentsOf: bigEndianBytes(~crc))
        }
    }
}

private func bigEndianBytes(_ value: UInt32) -> [UInt8] {
    [UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
}
