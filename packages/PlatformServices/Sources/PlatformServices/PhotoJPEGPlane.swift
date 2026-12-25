import Foundation

struct PhotoJPEGPlane {
    typealias Lanes = SIMD8<Int16>
    private typealias Wide = SIMD8<UInt32>

    let columns: Int
    let rows: Int
    private(set) var coefficients: [Int16]
    private(set) var present: [SIMD4<UInt64>]
    private var positions = [Int](repeating: 0, count: 64)
    private var corrections = [Wide](repeating: .zero, count: 8)
    private var reciprocals = [Wide](repeating: .zero, count: 8)
    private var shifts = [Wide](repeating: .zero, count: 8)

    init(columns: Int, rows: Int, table: [UInt8]) {
        self.columns = columns
        self.rows = rows
        coefficients = [Int16](repeating: 0, count: columns * rows * 64)
        present = [SIMD4<UInt64>](repeating: .zero, count: columns * rows)
        for (position, index) in JPEGEncodingTables.zigzag.enumerated() {
            positions[index] = position
            let divisor = UInt32(table[position]) * 8
            var shift = UInt32(47 - divisor.leadingZeroBitCount)
            var reciprocal = (1 << shift) / divisor, correction = divisor / 2
            let rest = (1 << shift) % divisor
            if rest == 0 {
                reciprocal /= 2
                shift -= 1
            } else if rest <= divisor / 2 {
                correction += 1
            } else {
                reciprocal += 1
            }
            corrections[index / 8][index % 8] = correction
            reciprocals[index / 8][index % 8] = reciprocal
            shifts[index / 8][index % 8] = shift
        }
    }

    func average(column: Int, row: Int) -> Int32 {
        let last = row < rows ? column : column | 1
        return Int32(coefficients[(min(row, rows - 1) * columns + min(last, columns - 1)) * 64])
    }

    @_optimize(speed)
    mutating func store(_ block: inout [Lanes], column: Int, row: Int) {
        Self.transpose(&block)
        Self.transform(&block, final: false)
        Self.transpose(&block)
        Self.transform(&block, final: true)
        let index = row * columns + column, start = index * 64
        var found = SIMD4<UInt64>.zero
        for line in 0 ..< 8 {
            let sign = block[line] &>> 15
            let magnitude = Wide(truncatingIfNeeded: (block[line] ^ sign) &- sign)
            let level = ((magnitude &+ corrections[line]) &* reciprocals[line]) &>> shifts[line]
            if level == .zero { continue }
            let value = (Lanes(truncatingIfNeeded: level) ^ sign) &- sign
            for lane in 0 ..< 8 where level[lane] != 0 {
                let position = positions[line * 8 + lane]
                coefficients[start + position] = value[lane]
                found[0] |= 1 << UInt64(position)
                if level[lane] > 1 { found[1] |= 1 << UInt64(position) }
                if level[lane] > 3 { found[2] |= 1 << UInt64(position) }
            }
        }
        present[index] = found
    }

    @inline(__always)
    private static func zip(_ even: SIMD4<Int16>, _ odd: SIMD4<Int16>) -> Lanes {
        var result = Lanes()
        result.evenHalf = even
        result.oddHalf = odd
        return result
    }

    @inline(__always)
    private static func transpose(_ block: inout [Lanes]) {
        for _ in 0 ..< 3 {
            let a = block[0], b = block[1], c = block[2], d = block[3], e = block[4], f = block[5], g = block[6], h = block[7]
            block[0] = zip(a.lowHalf, e.lowHalf)
            block[1] = zip(a.highHalf, e.highHalf)
            block[2] = zip(b.lowHalf, f.lowHalf)
            block[3] = zip(b.highHalf, f.highHalf)
            block[4] = zip(c.lowHalf, g.lowHalf)
            block[5] = zip(c.highHalf, g.highHalf)
            block[6] = zip(d.lowHalf, h.lowHalf)
            block[7] = zip(d.highHalf, h.highHalf)
        }
    }

    @inline(__always)
    private static func transform(_ block: inout [Lanes], final: Bool) {
        typealias Terms = SIMD8<Int32>
        @inline(__always)
        func wide(_ index: Int) -> Terms { Terms(truncatingIfNeeded: block[index]) }
        let shift: Int32 = final ? 15 : 11
        @inline(__always)
        func narrow(_ value: Terms) -> Lanes {
            Lanes(truncatingIfNeeded: (value &+ (1 << (shift - 1))) &>> Terms(repeating: shift))
        }
        @inline(__always)
        func scaled(_ value: Terms) -> Lanes {
            Lanes(truncatingIfNeeded: final ? (value &+ 2) &>> 2 : value &<< 2)
        }
        let a = wide(0), b = wide(1), c = wide(2), d = wide(3), e = wide(4), f = wide(5), g = wide(6), h = wide(7)
        let outer = a &+ h, inner = d &+ e, second = b &+ g, third = c &+ f
        let sum = outer &+ inner, middle = second &+ third
        let wing = outer &- inner, core = second &- third
        block[0] = scaled(sum &+ middle)
        block[4] = scaled(sum &- middle)
        let shared = (core &+ wing) &* 4433
        block[2] = narrow(shared &+ wing &* 6270)
        block[6] = narrow(shared &- core &* 15137)

        let p = d &- e, q = c &- f, r = b &- g, s = a &- h
        let turn = (p &+ r &+ q &+ s) &* 9633
        let near = (p &+ s) &* -7373, far = (q &+ r) &* -20995
        let odd = (p &+ r) &* -16069 &+ turn, even = (q &+ s) &* -3196 &+ turn
        block[7] = narrow(p &* 2446 &+ near &+ odd)
        block[5] = narrow(q &* 16819 &+ far &+ even)
        block[3] = narrow(r &* 25172 &+ far &+ odd)
        block[1] = narrow(s &* 12299 &+ near &+ even)
    }
}

struct PhotoJPEGStrip {
    private typealias Lanes = PhotoJPEGPlane.Lanes
    private typealias Wide = SIMD8<Int32>

    private let width: Int
    private let stride: Int
    private let layout: PlatformPhotoJPEG.Layout
    private var last = 0
    private var luma: [Lanes]
    private var blue: [Lanes]
    private var red: [Lanes]
    private var block = [Lanes](repeating: .zero, count: 8)

    init(width: Int, across: Int, layout: PlatformPhotoJPEG.Layout) {
        self.width = width
        self.layout = layout
        stride = across * 2
        luma = [Lanes](repeating: .zero, count: stride * 16)
        blue = luma
        red = luma
    }

    @_optimize(speed)
    mutating func read(_ bytes: [UInt8], lines: Int) {
        last = lines - 1
        for line in 0 ..< lines {
            for column in 0 ..< stride {
                let start = (line * width + column * 8) * 4, end = (line * width + width - 1) * 4
                let r, g, b: Wide
                switch layout {
                case .bgrx:
                    b = Self.load(bytes, from: start, through: end)
                    g = Self.load(bytes, from: start + 1, through: end + 1)
                    r = Self.load(bytes, from: start + 2, through: end + 2)
                case .premultipliedRGBA:
                    let white = 255 &- Self.load(bytes, from: start + 3, through: end + 3), full = Wide(repeating: 255)
                    r = pointwiseMin(Self.load(bytes, from: start, through: end) &+ white, full)
                    g = pointwiseMin(Self.load(bytes, from: start + 1, through: end + 1) &+ white, full)
                    b = pointwiseMin(Self.load(bytes, from: start + 2, through: end + 2) &+ white, full)
                }
                let index = line * stride + column
                luma[index] = Self.sample(r &* 19595 &+ g &* 38470 &+ b &* 7471 &- (127 << 16 | 32768))
                blue[index] = Self.sample(b &* 32768 &- r &* 11059 &- g &* 21709 &+ 32767)
                red[index] = Self.sample(r &* 32768 &- g &* 27439 &- b &* 5329 &+ 32767)
            }
        }
    }

    @inline(__always)
    private static func load(_ bytes: [UInt8], from start: Int, through end: Int) -> Wide {
        guard start + 28 <= end else {
            var result = Wide()
            for lane in 0 ..< 8 { result[lane] = Int32(bytes[min(start + lane * 4, end)]) }
            return result
        }
        return Wide(Int32(bytes[start]), Int32(bytes[start + 4]), Int32(bytes[start + 8]), Int32(bytes[start + 12]),
                    Int32(bytes[start + 16]), Int32(bytes[start + 20]), Int32(bytes[start + 24]), Int32(bytes[start + 28]))
    }

    @inline(__always)
    private static func sample(_ value: Wide) -> Lanes { Lanes(truncatingIfNeeded: value &>> 16) }

    mutating func write(column: Int, row: Int, luma target: inout PhotoJPEGPlane, blue blueTarget: inout PhotoJPEGPlane, red redTarget: inout PhotoJPEGPlane) {
        for y in 0 ... last / 8 {
            for x in column * 2 ..< min(column * 2 + 2, target.columns) {
                for line in 0 ..< 8 { block[line] = luma[min(y * 8 + line, last) * stride + x] }
                target.store(&block, column: x, row: row * 2 + y)
            }
        }
        average(blue, column: column)
        blueTarget.store(&block, column: column, row: row)
        average(red, column: column)
        redTarget.store(&block, column: column, row: row)
    }

    private mutating func average(_ samples: [Lanes], column: Int) {
        for line in 0 ..< 8 {
            let top = min(line, last / 2) * 2, bottom = min(top + 1, last)
            let left = samples[top * stride + column * 2] &+ samples[bottom * stride + column * 2]
            let right = samples[top * stride + column * 2 + 1] &+ samples[bottom * stride + column * 2 + 1]
            let sum = Lanes(lowHalf: left.evenHalf &+ left.oddHalf, highHalf: right.evenHalf &+ right.oddHalf)
            block[line] = (sum &+ Lanes(1, 2, 1, 2, 1, 2, 1, 2)) &>> 2
        }
    }
}
