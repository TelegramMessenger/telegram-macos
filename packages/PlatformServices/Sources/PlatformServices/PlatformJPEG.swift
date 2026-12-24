import Foundation

enum PlatformJPEG {
    private typealias Tables = JPEGEncodingTables
    private typealias Block = [SIMD4<Float>]

    static func encode(width: Int, height: Int, pixels: PlatformPixels, quality: Double, tagged: Bool) -> Data? {
        guard (1...65_500).contains(width), (1...65_500).contains(height), width <= (16 << 20) / height,
              pixels.premultipliedRGBA.count == width * height * 4, (0...1).contains(quality) else { return nil }
        let tables = Tables(quality: quality)
        var file = Data([0xff, 0xd8])
        func segment(_ marker: UInt8, _ payload: [UInt8]) {
            file.append(contentsOf: [0xff, marker] + imageWord(payload.count + 2))
            file.append(contentsOf: payload)
        }
        segment(0xe0, Array("JFIF\0".utf8) + [1, 1, 0, 0, 1, 0, 1, 0, 0])
        if tagged {
            guard let profile = PortableImageProfile.data(pixels.colorSpace) else { return nil }
            let limit = PortableImageProfile.partSize
            let count = (profile.count + limit - 1) / limit
            for part in 0..<count {
                let start = profile.startIndex + part * limit
                let header = Array("ICC_PROFILE\0".utf8) + [UInt8(part + 1), UInt8(count)]
                segment(0xe2, header + profile[start..<min(start + limit, profile.endIndex)])
            }
        }
        segment(0xdb, [0] + tables.luminance + [1] + tables.chrominance)
        segment(0xc0, [8] + imageWord(height) + imageWord(width) + [3, 1, 0x11, 0, 2, 0x11, 1, 3, 0x11, 1])
        segment(0xc4, [Tables.dcY, Tables.acY, Tables.dcC, Tables.acC].flatMap { $0.definition })
        segment(0xda, [3, 1, 0, 2, 0x11, 3, 0x11, 0, 63, 0])

        let bytes = pixels.premultipliedRGBA
        var scan = Scan()
        var block = Block(repeating: .zero, count: 64)
        var coefficients = [Int](repeating: 0, count: 3 * 64)
        let zigzag = Tables.zigzag, scales = tables.scales
        for top in stride(from: 0, to: height, by: 8) {
            let rows = min(8, height - top)
            let start = bytes.startIndex + top * width * 4
            let strip = Array(bytes[start..<(start + rows * width * 4)])
            for left in stride(from: 0, to: width, by: 8) {
                for y in 0..<8 {
                    let row = min(y, rows - 1) * width
                    for x in 0..<8 {
                        let offset = (row + min(left + x, width - 1)) * 4
                        let background = 255 - strip[offset + 3]
                        let r = Float(min(255, Int(strip[offset]) + Int(background)))
                        let g = Float(min(255, Int(strip[offset + 1]) + Int(background)))
                        let b = Float(min(255, Int(strip[offset + 2]) + Int(background)))
                        let luma = 0.299 * r + 0.587 * g + 0.114 * b
                        block[y * 8 + x] = SIMD4(luma - 128, (b - luma) / 1.772, (r - luma) / 1.402, 0)
                    }
                }
                for i in 0..<8 { transform(&block, start: i * 8, step: 1) }
                for i in 0..<8 { transform(&block, start: i, step: 8) }
                var end = 1
                for i in 0..<64 {
                    let value = block[zigzag[i]] * scales[zigzag[i]]
                    let isZero = all(value .< 0.5 .& value .> -0.5)
                    if !isZero { end = i + 1 }
                    coefficients[i] = isZero ? 0 : nearest(value.x)
                    coefficients[i + 64] = isZero ? 0 : nearest(value.y)
                    coefficients[i + 128] = isZero ? 0 : nearest(value.z)
                }
                scan.write(coefficients, end: end, channel: 0, dc: Tables.dcY.codes, ac: Tables.acY.codes)
                scan.write(coefficients, end: end, channel: 1, dc: Tables.dcC.codes, ac: Tables.acC.codes)
                scan.write(coefficients, end: end, channel: 2, dc: Tables.dcC.codes, ac: Tables.acC.codes)
            }
            if scan.bytes.count >= 64 * 1024 {
                file.append(contentsOf: scan.bytes)
                scan.bytes.removeAll(keepingCapacity: true)
            }
        }
        scan.finish()
        file.append(contentsOf: scan.bytes)
        file.append(contentsOf: [0xff, 0xd9])
        return file
    }

    static func nearest(_ value: Float) -> Int {
        Int(value + (value < 0 ? -Float(0.5).nextDown : Float(0.5).nextDown))
    }

    @inline(__always) private static func transform(_ block: inout Block, start: Int, step: Int) {
        let x0 = block[start], x1 = block[start + step], x2 = block[start + step * 2], x3 = block[start + step * 3]
        let x4 = block[start + step * 4], x5 = block[start + step * 5], x6 = block[start + step * 6], x7 = block[start + step * 7]
        let a = x0 + x7, b = x1 + x6, c = x2 + x5, d = x3 + x4
        let even = (a - d + b - c) * 0.70710678
        block[start] = a + d + b + c
        block[start + step * 4] = a + d - b - c
        block[start + step * 2] = a - d + even
        block[start + step * 6] = a - d - even

        let p = x3 - x4 + x2 - x5
        let q = (x2 - x5 + x1 - x6) * 0.70710678
        let r = x1 - x6 + x0 - x7
        let shared = (p - r) * 0.38268343
        let low = r * 1.30656296 + shared
        let high = p * 0.54119610 + shared
        block[start + step] = x0 - x7 + q + low
        block[start + step * 7] = x0 - x7 + q - low
        block[start + step * 3] = x0 - x7 - q - high
        block[start + step * 5] = x0 - x7 - q + high
    }

    private struct Scan {
        var bytes = [UInt8]()
        private var previous = [0, 0, 0]
        private var buffer = 0
        private var pending = 0

        mutating func write(_ coefficients: [Int], end: Int, channel: Int, dc: [Tables.Code], ac: [Tables.Code]) {
            let start = channel * 64, first = coefficients[start]
            coefficient(first - previous[channel], zeros: 0, table: dc)
            previous[channel] = first
            var zeros = 0
            for index in start + 1..<start + end {
                let value = coefficients[index]
                if value == 0 {
                    zeros += 1
                    continue
                }
                while zeros >= 16 {
                    emit(ac[0xf0])
                    zeros -= 16
                }
                coefficient(value, zeros: zeros, table: ac)
                zeros = 0
            }
            if zeros > 0 || end < 64 { emit(ac[0]) }
        }

        private mutating func coefficient(_ value: Int, zeros: Int, table: [Tables.Code]) {
            let length = Int.bitWidth - abs(value).leadingZeroBitCount
            emit(table[(zeros << 4) | length])
            bits(value < 0 ? value + (1 << length) - 1 : value, length)
        }

        private mutating func emit(_ code: Tables.Code) {
            bits(code.value, code.length)
        }

        private mutating func bits(_ value: Int, _ length: Int) {
            buffer = (buffer << length) | value
            pending += length
            while pending >= 8 {
                pending -= 8
                let byte = UInt8(truncatingIfNeeded: buffer >> pending)
                bytes.append(byte)
                if byte == 0xff { bytes.append(0) }
            }
        }

        mutating func finish() {
            if pending > 0 { bits((1 << (8 - pending)) - 1, 8 - pending) }
        }
    }
}
