import Foundation

struct PhotoJPEGPlane {
    typealias Lanes = SIMD8<Int16>
    private typealias Levels = SIMD8<UInt16>
    private typealias Wide = SIMD8<UInt32>
    private typealias Table = (Levels, Levels, Levels, Levels, Levels, Levels, Levels, Levels)

    let columns: Int
    let rows: Int
    private(set) var levels: [UInt16]
    private(set) var present: [UInt64]
    private(set) var averages: [Int16]
    private var positions = [Int](repeating: 0, count: 64)
    private let corrections: Table
    private let reciprocals: Table
    private let scales: Table
    private var natural: [Lanes]
    private var found: [UInt64]

    init(columns: Int, rows: Int, table: [UInt8]) {
        self.columns = columns
        self.rows = rows
        levels = [UInt16](repeating: 0, count: columns * 64)
        present = [UInt64](repeating: 0, count: columns * 4)
        natural = [Lanes](repeating: .zero, count: columns * 8)
        found = [UInt64](repeating: 0, count: columns)
        averages = [Int16](repeating: 0, count: columns * rows)
        var factors = [[Levels]](repeating: [Levels](repeating: .zero, count: 8), count: 3)
        for (position, index) in JPEGEncodingTables.zigzag.enumerated() {
            positions[index % 8 * 8 + index / 8] = position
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
            for (kind, factor) in [correction, reciprocal, 1 << (32 - shift)].enumerated() { factors[kind][index / 8][index % 8] = UInt16(factor) }
        }
        let tables = factors.map { ($0[0], $0[1], $0[2], $0[3], $0[4], $0[5], $0[6], $0[7]) }
        (corrections, reciprocals, scales) = (tables[0], tables[1], tables[2])
    }

    func average(column: Int, row: Int) -> Int32 {
        let last = row < rows ? column : column | 1
        return Int32(averages[min(row, rows - 1) * columns + min(last, columns - 1)])
    }

    mutating func transform(_ samples: [Lanes], stride: Int, start: Int, lines: Int, row: Int) {
        var blocks: [Lanes] = [], masks: [UInt64] = []
        swap(&blocks, &natural)
        swap(&masks, &found)
        convert(samples, stride: stride, start: start, lines: lines, into: &blocks, &masks)
        for column in 0 ..< columns {
            let first = blocks[column * 8][0]
            averages[row * columns + column] = first & 1 == 0 ? first >> 1 : 0 - first >> 1
        }
        sort(blocks, masks)
        swap(&blocks, &natural)
        swap(&masks, &found)
    }

    @_optimize(speed)
    @inline(never)
    private func convert(_ samples: [Lanes], stride: Int, start: Int, lines: Int, into blocks: inout [Lanes], _ masks: inout [UInt64]) {
        for column in 0 ..< columns {
            @inline(__always)
            func line(_ index: Int) -> Lanes { samples[min(index, lines - 1) * stride + start + column] }
            var block = PhotoJPEGBlock(a: line(0), b: line(1), c: line(2), d: line(3), e: line(4), f: line(5), g: line(6), h: line(7))
            block.transform()
            masks[column] = quantize(&block)
            let first = column * 8
            precondition(first >= 0 && first <= blocks.count - 8)
            (blocks[first], blocks[first &+ 1], blocks[first &+ 2], blocks[first &+ 3]) = (block.a, block.b, block.c, block.d)
            (blocks[first &+ 4], blocks[first &+ 5], blocks[first &+ 6], blocks[first &+ 7]) = (block.e, block.f, block.g, block.h)
        }
    }

    @_optimize(speed)
    @inline(never)
    private mutating func sort(_ blocks: [Lanes], _ masks: [UInt64]) {
        for column in 0 ..< columns {
            var rest = masks[column], some: UInt64 = 0, more: UInt64 = 0, most: UInt64 = 0
            while rest != 0 {
                let index = rest.trailingZeroBitCount
                rest &= rest - 1
                let level = blocks[column * 8 + index % 8][index / 8], position = positions[index]
                levels[column * 64 + position] = UInt16(truncatingIfNeeded: level)
                some |= 1 &<< UInt64(position)
                more |= (level > 3 ? 1 : 0) &<< UInt64(position)
                most |= (level > 7 ? 1 : 0) &<< UInt64(position)
            }
            present[column * 4] = some
            present[column * 4 + 1] = more
            present[column * 4 + 2] = most
        }
    }

    @_optimize(speed)
    @inline(never)
    private func quantize(_ block: inout PhotoJPEGBlock) -> UInt64 {
        let a = Self.quantized(block.a, corrections.0, reciprocals.0, scales.0), b = Self.quantized(block.b, corrections.1, reciprocals.1, scales.1)
        let c = Self.quantized(block.c, corrections.2, reciprocals.2, scales.2), d = Self.quantized(block.d, corrections.3, reciprocals.3, scales.3)
        let e = Self.quantized(block.e, corrections.4, reciprocals.4, scales.4), f = Self.quantized(block.f, corrections.5, reciprocals.5, scales.5)
        let g = Self.quantized(block.g, corrections.6, reciprocals.6, scales.6), h = Self.quantized(block.h, corrections.7, reciprocals.7, scales.7)
        block = PhotoJPEGBlock(a: Lanes(truncatingIfNeeded: a), b: Lanes(truncatingIfNeeded: b), c: Lanes(truncatingIfNeeded: c), d: Lanes(truncatingIfNeeded: d),
                               e: Lanes(truncatingIfNeeded: e), f: Lanes(truncatingIfNeeded: f), g: Lanes(truncatingIfNeeded: g), h: Lanes(truncatingIfNeeded: h))
        let upper = Self.bit(a, 0) | Self.bit(b, 1) | Self.bit(c, 2) | Self.bit(d, 3)
        let lower = Self.bit(e, 4) | Self.bit(f, 5) | Self.bit(g, 6) | Self.bit(h, 7)
        let found = SIMD8<UInt8>(truncatingIfNeeded: upper | lower)
        let left = UInt64(found[0]) | UInt64(found[1]) << 8 | UInt64(found[2]) << 16 | UInt64(found[3]) << 24
        let right = UInt64(found[4]) | UInt64(found[5]) << 8 | UInt64(found[6]) << 16 | UInt64(found[7]) << 24
        return (left | right << 32) & ~1
    }

    @inline(__always)
    private static func quantized(_ line: Lanes, _ correction: Levels, _ reciprocal: Levels, _ scale: Levels) -> Levels {
        let sign = line &>> 15
        let magnitude = Levels(truncatingIfNeeded: (line ^ sign) &- sign) &+ correction
        let level = high(high(magnitude, reciprocal), scale)
        return (level &+ level) &- Levels(truncatingIfNeeded: sign)
    }

    @inline(__always)
    private static func high(_ value: Levels, _ factor: Levels) -> Levels {
        Levels(truncatingIfNeeded: (Wide(truncatingIfNeeded: value) &* Wide(truncatingIfNeeded: factor)) &>> 16)
    }

    @inline(__always)
    private static func bit(_ level: Levels, _ row: UInt16) -> Levels { ((1 &- level) &>> 15) &<< row }
}

struct PhotoJPEGBlock {
    typealias Lanes = SIMD8<Int16>
    private typealias Terms = SIMD8<Int32>

    var a, b, c, d, e, f, g, h: Lanes

    @_optimize(speed)
    @inline(never)
    mutating func transform() {
        for _ in 0 ..< 3 { mix() }
        pass(final: false)
        for _ in 0 ..< 3 { mix() }
        pass(final: true)
    }

    @inline(__always)
    private mutating func mix() {
        @inline(__always)
        func zip(_ even: SIMD4<Int16>, _ odd: SIMD4<Int16>) -> Lanes {
            var result = Lanes()
            (result.evenHalf, result.oddHalf) = (even, odd)
            return result
        }
        (a, b, c, d, e, f, g, h) = (zip(a.lowHalf, e.lowHalf), zip(a.highHalf, e.highHalf), zip(b.lowHalf, f.lowHalf), zip(b.highHalf, f.highHalf),
                                    zip(c.lowHalf, g.lowHalf), zip(c.highHalf, g.highHalf), zip(d.lowHalf, h.lowHalf), zip(d.highHalf, h.highHalf))
    }

    @inline(__always)
    private mutating func pass(final: Bool) {
        @inline(__always)
        func sum(_ x: Lanes, _ y: Lanes, _ first: Int32, _ second: Int32) -> Terms {
            Terms(truncatingIfNeeded: x) &* first &+ Terms(truncatingIfNeeded: y) &* second
        }
        let shift: Int32 = final ? 15 : 11
        @inline(__always)
        func narrow(_ value: Terms) -> Lanes {
            Lanes(truncatingIfNeeded: (value &+ (1 << (shift - 1))) &>> Terms(repeating: shift))
        }
        @inline(__always)
        func scaled(_ value: Lanes) -> Lanes { final ? (value &+ 2) &>> 2 : value &<< 2 }
        let outer = a &+ h, inner = d &+ e, second = b &+ g, third = c &+ f
        let whole = outer &+ inner, middle = second &+ third
        let wing = outer &- inner, core = second &- third
        let p = d &- e, q = c &- f, r = b &- g, s = a &- h
        let odd = sum(p &+ r, q &+ s, -6436, 9633), even = sum(p &+ r, q &+ s, 9633, 6437)
        a = scaled(whole &+ middle)
        e = scaled(whole &- middle)
        c = narrow(sum(wing, core, 10_703, 4433))
        g = narrow(sum(wing, core, 4433, -10_704))
        h = narrow(sum(p, s, -4927, -7373) &+ odd)
        b = narrow(sum(p, s, -7373, 4926) &+ even)
        f = narrow(sum(q, r, -4176, -20_995) &+ even)
        d = narrow(sum(q, r, -20_995, 4177) &+ odd)
    }
}

struct PhotoJPEGStrip {
    typealias Lanes = SIMD8<Int16>
    private typealias Pixels = SIMD32<UInt8>
    private typealias Terms = SIMD8<Int32>

    private let across: Int
    private let width: Int
    private let layout: PlatformPhotoJPEG.Layout
    private var pixels: [Pixels]
    private(set) var luma: [Lanes]
    private(set) var blue: [Lanes]
    private(set) var red: [Lanes]
    private var wideBlue: [Lanes]
    private var wideRed: [Lanes]

    init(width: Int, across: Int, layout: PlatformPhotoJPEG.Layout) {
        self.width = width
        self.across = across
        self.layout = layout
        pixels = [Pixels](repeating: .zero, count: across * 2)
        luma = [Lanes](repeating: .zero, count: across * 32)
        wideBlue = luma
        wideRed = luma
        blue = [Lanes](repeating: .zero, count: across * 8)
        red = blue
    }

    mutating func read(_ bytes: [UInt8], lines: Int) {
        for line in 0 ..< lines {
            load(bytes, from: line * width * 4)
            switch layout {
            case .bgrx: convertBGRX(line: line)
            case .premultipliedRGBA: convertRGBA(line: line)
            }
        }
        for line in 0 ... (lines - 1) / 2 {
            Self.halve(wideBlue, top: line * 2, bottom: min(line * 2 + 1, lines - 1), into: &blue, line: line, across: across)
            Self.halve(wideRed, top: line * 2, bottom: min(line * 2 + 1, lines - 1), into: &red, line: line, across: across)
        }
    }

    @_optimize(speed)
    @inline(never)
    private mutating func load(_ bytes: [UInt8], from start: Int) {
        let full = width / 8
        var offset = start
        for column in 0 ..< full {
            pixels[column] = Self.pixels(bytes, offset)
            offset += 32
        }
        for column in full ..< pixels.count {
            for lane in 0 ..< 32 { pixels[column][lane] = bytes[start + min(column * 8 + lane / 4, width - 1) * 4 + lane % 4] }
        }
    }

    @inline(__always)
    private static func pixels(_ bytes: [UInt8], _ start: Int) -> Pixels {
        precondition(start >= 0 && start <= bytes.count - 32)
        @inline(__always)
        func eight(_ i: Int) -> SIMD8<UInt8> {
            SIMD8(bytes[i], bytes[i &+ 1], bytes[i &+ 2], bytes[i &+ 3], bytes[i &+ 4], bytes[i &+ 5], bytes[i &+ 6], bytes[i &+ 7])
        }
        return Pixels(lowHalf: SIMD16(lowHalf: eight(start), highHalf: eight(start &+ 8)), highHalf: SIMD16(lowHalf: eight(start &+ 16), highHalf: eight(start &+ 24)))
    }

    @_optimize(speed)
    @inline(never)
    private mutating func convertBGRX(line: Int) {
        for column in 0 ..< pixels.count {
            let even = pixels[column].evenHalf, odd = pixels[column].oddHalf
            store(Terms(truncatingIfNeeded: even.oddHalf), Terms(truncatingIfNeeded: odd.evenHalf), Terms(truncatingIfNeeded: even.evenHalf), line * pixels.count + column)
        }
    }

    @_optimize(speed)
    @inline(never)
    private mutating func convertRGBA(line: Int) {
        for column in 0 ..< pixels.count {
            let even = pixels[column].evenHalf, odd = pixels[column].oddHalf
            let alpha = Terms(truncatingIfNeeded: odd.oddHalf)
            @inline(__always)
            func onWhite(_ value: SIMD8<UInt8>) -> Terms {
                let excess = Terms(truncatingIfNeeded: value) &- alpha
                return 255 &+ (excess & (excess &>> 31))
            }
            store(onWhite(even.evenHalf), onWhite(odd.evenHalf), onWhite(even.oddHalf), line * pixels.count + column)
        }
    }

    @inline(__always)
    private mutating func store(_ r: Terms, _ g: Terms, _ b: Terms, _ index: Int) {
        luma[index] = Lanes(truncatingIfNeeded: g) &+ Self.sample(r &* 19595 &- g &* 27066 &+ b &* 7471 &- (127 << 16 | 32768))
        wideBlue[index] = Self.sample(b &* 32768 &- r &* 11059 &- g &* 21709 &+ 32767)
        wideRed[index] = Self.sample(r &* 32768 &- g &* 27439 &- b &* 5329 &+ 32767)
    }

    @inline(__always)
    private static func sample(_ value: Terms) -> Lanes { Lanes(truncatingIfNeeded: value &>> 16) }

    @_optimize(speed)
    @inline(never)
    private static func halve(_ samples: [Lanes], top: Int, bottom: Int, into result: inout [Lanes], line: Int, across: Int) {
        for column in 0 ..< across {
            let left = samples[(top * across + column) * 2] &+ samples[(bottom * across + column) * 2]
            let right = samples[(top * across + column) * 2 + 1] &+ samples[(bottom * across + column) * 2 + 1]
            let sum = Lanes(lowHalf: left.evenHalf &+ left.oddHalf, highHalf: right.evenHalf &+ right.oddHalf)
            result[line * across + column] = (sum &+ Lanes(1, 2, 1, 2, 1, 2, 1, 2)) &>> 2
        }
    }
}
