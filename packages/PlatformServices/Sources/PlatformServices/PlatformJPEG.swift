import Foundation

enum PlatformJPEG {
    private typealias Tables = JPEGEncodingTables
    private typealias Row = SIMD8<Float>

    static func encode(width: Int, height: Int, pixels: PlatformPixels, quality: Double, tagged: Bool) -> Data? {
        guard (1...65_500).contains(width), (1...65_500).contains(height), width <= (16 << 20) / height,
              pixels.premultipliedRGBA.count == width * height * 4, (0...1).contains(quality) else { return nil }
        let tables = Tables(quality: quality)
        var file = Data.jpegHeader
        if tagged {
            guard let profile = PortableImageProfile.data(pixels.colorSpace) else { return nil }
            let limit = PortableImageProfile.partSize
            let count = (profile.count + limit - 1) / limit
            for part in 0..<count {
                let start = profile.startIndex + part * limit
                let header = Array("ICC_PROFILE\0".utf8) + [UInt8(part + 1), UInt8(count)]
                file.appendJPEGSegment(0xe2, header + profile[start..<min(start + limit, profile.endIndex)])
            }
        }
        file.appendJPEGSegment(0xdb, [0] + tables.luminance + [1] + tables.chrominance)
        file.appendJPEGSegment(0xc0, [8] + imageWord(height) + imageWord(width) + [3, 1, 0x11, 0, 2, 0x11, 1, 3, 0x11, 1])
        file.appendJPEGSegment(0xc4, [Tables.dcY, Tables.acY, Tables.dcC, Tables.acC].flatMap { $0.definition })
        file.appendJPEGSegment(0xda, [3, 1, 0, 2, 0x11, 3, 0x11, 0, 63, 0])

        let bytes = pixels.premultipliedRGBA
        var scan = Scan(scales: tables.scales)
        var words = [UInt32](repeating: 0, count: width * 8)
        var luma = [Float](repeating: 0, count: width * 8), blue = luma, red = luma
        for top in stride(from: 0, to: height, by: 8) {
            let start = bytes.startIndex + top * width * 4
            pack(Array(bytes[start..<(start + min(8, height - top) * width * 4)]), width: width, into: &words)
            split(words, &luma, &blue, &red)
            for left in stride(from: 0, to: width, by: 8) {
                let flat = isFlat(words, width: width, left: left)
                scan.write(luma, width: width, left: left, flat: flat, channel: 0)
                scan.write(blue, width: width, left: left, flat: flat, channel: 1)
                scan.write(red, width: width, left: left, flat: flat, channel: 2)
            }
            if scan.writer.count >= 64 * 1024 { scan.writer.move(to: &file) }
        }
        scan.writer.finish(to: &file)
        file.append(contentsOf: [0xff, 0xd9])
        return file
    }

    private static func pack(_ strip: [UInt8], width: Int, into words: inout [UInt32]) {
        let count = strip.count / 4
        precondition(count <= words.count)
        for i in 0..<count {
            words[i] = UInt32(strip[i &* 4]) | UInt32(strip[i &* 4 &+ 1]) << 8 | UInt32(strip[i &* 4 &+ 2]) << 16 | UInt32(strip[i &* 4 &+ 3]) << 24
        }
        for i in count..<words.count { words[i] = words[i - width] }
    }

    private static func split(_ words: [UInt32], _ luma: inout [Float], _ blue: inout [Float], _ red: inout [Float]) {
        let count = words.count
        precondition(luma.count == count && blue.count == count && red.count == count)
        for i in 0..<count {
            let word = words[i], alpha = Int32(bitPattern: word &>> 24)
            func level(_ shift: UInt32) -> Float {
                let room = alpha &- Int32(bitPattern: word &>> shift & 255)
                return Float(255 &- (room & ~(room &>> 31)))
            }
            let r = level(0), g = level(8), b = level(16)
            let y = 0.299 * r + 0.587 * g + 0.114 * b
            luma[i] = y - 128
            blue[i] = (b - y) / 1.772
            red[i] = (r - y) / 1.402
        }
    }

    private static func isFlat(_ words: [UInt32], width: Int, left: Int) -> Bool {
        guard left + 8 <= width else { return false }
        for y in 0..<8 {
            let start = y * width + left
            precondition(start >= 0 && start <= words.count - 8)
            var difference: UInt32 = 0
            for x in 0..<8 { difference |= words[start &+ x] ^ words[left] }
            if difference != 0 { return false }
        }
        return true
    }

    private struct Block {
        var a, b, c, d, e, f, g, h: Row

        @inline(__always)
        init(_ plane: [Float], width: Int, left: Int) {
            @inline(__always)
            func row(_ y: Int) -> Row {
                let i = y * width + left
                guard left + 8 <= width else {
                    var row = Row()
                    for x in 0..<8 { row[x] = plane[i + min(x, width - left - 1)] }
                    return row
                }
                precondition(i >= 0 && i <= plane.count - 8)
                return Row(plane[i], plane[i &+ 1], plane[i &+ 2], plane[i &+ 3], plane[i &+ 4], plane[i &+ 5], plane[i &+ 6], plane[i &+ 7])
            }
            (a, b, c, d, e, f, g, h) = (row(0), row(1), row(2), row(3), row(4), row(5), row(6), row(7))
        }

        @inline(never)
        mutating func transform() {
            transpose()
            let p0 = a + h, p1 = b + g, p2 = c + f, p3 = d + e
            let m0 = a - h, m1 = b - g, m2 = c - f, m3 = d - e
            let even = (p0 - p3 + p1 - p2) * 0.70710678
            let p = m3 + c - f
            let q = (m2 + b - g) * 0.70710678
            let r = m1 + a - h
            let shared = (p - r) * 0.38268343
            let low = r * 1.30656296 + shared
            let high = p * 0.54119610 + shared
            (a, e) = (p0 + p3 + p1 + p2, p0 + p3 - p1 - p2)
            (c, g) = (p0 - p3 + even, p0 - p3 - even)
            (b, h) = (m0 + q + low, m0 + q - low)
            (d, f) = (m0 - q - high, m0 - q + high)
        }

        @inline(__always)
        private mutating func transpose() {
            func mix(_ x: SIMD4<Float>, _ y: SIMD4<Float>) -> Row {
                var row = Row()
                (row.evenHalf, row.oddHalf) = (x, y)
                return row
            }
            for _ in 0..<3 {
                (a, b, c, d, e, f, g, h) = (mix(a.lowHalf, e.lowHalf), mix(a.highHalf, e.highHalf), mix(b.lowHalf, f.lowHalf), mix(b.highHalf, f.highHalf),
                                            mix(c.lowHalf, g.lowHalf), mix(c.highHalf, g.highHalf), mix(d.lowHalf, h.lowHalf), mix(d.highHalf, h.highHalf))
            }
        }

        @inline(never)
        func store(in values: inout [Float]) {
            precondition(values.count == 64)
            for i in 0..<8 { values[i] = a[i] }
            for i in 0..<8 { values[8 &+ i] = b[i] }
            for i in 0..<8 { values[16 &+ i] = c[i] }
            for i in 0..<8 { values[24 &+ i] = d[i] }
            for i in 0..<8 { values[32 &+ i] = e[i] }
            for i in 0..<8 { values[40 &+ i] = f[i] }
            for i in 0..<8 { values[48 &+ i] = g[i] }
            for i in 0..<8 { values[56 &+ i] = h[i] }
        }
    }

    private struct Scan {
        private let zigzag = Tables.zigzag
        private let codes = [Tables.dcY, Tables.acY, Tables.dcC, Tables.acC].map(\.codes)
        private let scales: [[Float]]
        private let low: [UInt32], high: [UInt32]
        private var values = [Float](repeating: 0, count: 64), levels = [Int32](repeating: 0, count: 64)
        private var previous: [Int32] = [0, 0, 0]
        var writer = JPEGScanWriter(capacity: 128 * 1024)

        init(scales: [[Float]]) {
            self.scales = scales
            let bits = (0..<64).map { UInt64(1) << UInt64(Tables.zigzag.firstIndex(of: $0)!) }
            low = bits.map { UInt32(truncatingIfNeeded: $0) }
            high = bits.map { UInt32(truncatingIfNeeded: $0 >> 32) }
        }

        mutating func write(_ plane: [Float], width: Int, left: Int, flat: Bool, channel: Int) {
            let scale = scales[min(channel, 1)]
            if flat {
                let pair = plane[left] + plane[left], row = pair + pair + pair + pair, twice = row + row
                levels[0] = Int32(((twice + twice + twice + twice) * scale[0]).rounded(.toNearestOrAwayFromZero))
                return write(nonzero: 0, channel: channel)
            }
            var block = Block(plane, width: width, left: left)
            block.transform()
            block.transform()
            block.store(in: &values)
            write(nonzero: Self.quantize(values, scale, low, high, into: &levels) & ~1, channel: channel)
        }

        @inline(never)
        private static func quantize(_ values: [Float], _ scale: [Float], _ low: [UInt32], _ high: [UInt32], into levels: inout [Int32]) -> UInt64 {
            precondition(values.count == 64 && scale.count == 64 && low.count == 64 && high.count == 64 && levels.count == 64)
            var lowBits: UInt32 = 0, highBits: UInt32 = 0
            for i in 0..<64 {
                let value = values[i] * scale[i], sign = Int32(bitPattern: value.bitPattern) &>> 31
                let size = Float(bitPattern: value.bitPattern & 0x7fff_ffff), sum = size + 0x1p23
                let tie = Int32(bitPattern: (size - (sum - 0x1p23)).bitPattern ^ Float(0.5).bitPattern)
                let level = Int32(bitPattern: sum.bitPattern &- Float(0x1p23).bitPattern) &+ 1 &+ ((tie | (0 &- tie)) &>> 31)
                levels[i] = (level ^ sign) &- sign
                let mask = UInt32(bitPattern: (0 &- level) &>> 31)
                lowBits |= low[i] & mask
                highBits |= high[i] & mask
            }
            return UInt64(lowBits) | UInt64(highBits) << 32
        }

        private mutating func write(nonzero: UInt64, channel: Int) {
            writer.reserveBlock()
            let kind = min(channel, 1) * 2, first = levels[0]
            put(first &- previous[channel], after: 0, codes[kind])
            previous[channel] = first
            let table = codes[kind + 1]
            var left = nonzero, last = 0
            while left != 0 {
                let index = left.trailingZeroBitCount
                left &= left &- 1
                var zeros = index &- last &- 1
                while zeros >= 16 {
                    put(0, after: 15, table)
                    zeros &-= 16
                }
                put(levels[zigzag[index]], after: zeros, table)
                last = index
            }
            if last < 63 { put(0, after: 0, table) }
        }

        @inline(__always)
        private mutating func put(_ value: Int32, after zeros: Int, _ table: [UInt32]) {
            let size = 32 &- value.magnitude.leadingZeroBitCount, code = table[zeros &<< 4 | size]
            let bits = UInt32(bitPattern: value &+ (value &>> 31)) & (1 &<< UInt32(size) &- 1)
            writer.put(code, bits: bits, length: UInt64(size))
        }
    }
}
