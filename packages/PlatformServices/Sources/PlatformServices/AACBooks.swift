import Foundation

struct AACBits {
    private(set) var bytes: [UInt8] = []
    private var held: UInt64 = 0
    private var width = 0

    mutating func write(_ value: Int, _ size: Int) {
        held = held << UInt64(size) | UInt64(value)
        width += size
        while width >= 8 {
            width -= 8
            bytes.append(UInt8(truncatingIfNeeded: held >> UInt64(width)))
        }
    }

    mutating func write(code: UInt32) { write(Int(code >> 5), Int(code & 31)) }

    mutating func align() { if width > 0 { write(0, 8 - width) } }
}

struct AACBooks {
    static let shared = AACBooks()
    static let largestStep = 60
    private static let escape = 11
    private static let unavailable: Int32 = 1 << 20

    let steps = (0 ..< 256).map { Float(exp2(Double($0 - 100) / 4)) }
    let curvedScales = (0 ..< 256).map { Float(exp2(-3 * Double($0 - 100) / 16)) }
    private let powers = (0 ..< 8192).map { Float(pow(Double($0), 4.0 / 3)) }
    private let stepLengths = AACCodebook.factors.codes.map { Float($0 & 31) }
    private let ones = Self.lengths(1, base: 3, isSigned: true)
    private let twos = Self.lengths(3, base: 3, isSigned: false)
    private let fours = Self.lengths(5, base: 9, isSigned: true)
    private let sevens = Self.lengths(7, base: 8, isSigned: false)
    private let twelves = Self.lengths(9, base: 13, isSigned: false)
    private let sixteens = Self.lengths(11, base: 17, isSigned: false)

    private static func lengths(_ book: Int, base: Int, isSigned: Bool) -> [UInt32] {
        let first = AACCodebook.spectrum[book - 1].codes, second = AACCodebook.spectrum[min(book, escape - 1)].codes
        return first.indices.map { symbol in
            var (signs, rest) = (UInt32(0), isSigned ? 0 : symbol)
            while rest > 0 {
                signs += rest % base == 0 ? 0 : 1
                rest /= base
            }
            return (first[symbol] & 31) + signs | ((second[symbol] & 31) + signs) << 16
        }
    }

    func power(_ level: SIMD4<Int32>) -> SIMD4<Float> {
        SIMD4(powers[Int(level.x)], powers[Int(level.y)], powers[Int(level.z)], powers[Int(level.w)])
    }

    func stepLength(from last: Int, to next: Int) -> Float { stepLengths[max(0, min(2 * Self.largestStep, next - last + Self.largestStep))] }

    func stepBits(from last: Int, to next: Int) -> Int { Int(stepLength(from: last, to: next)) }

    func costs(largest: Int, levels: ArraySlice<SIMD4<Int32>>, signs: ArraySlice<SIMD4<Float>>) -> SIMD16<Int32> {
        var (one, two, four, seven, twelve, sixteen) = (UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0))
        for (level, sign) in zip(levels, signs) {
            let (x, y, z, w) = (Int(level.x), Int(level.y), Int(level.z), Int(level.w))
            if largest <= 4 {
                let signed = Self.signed(level, sign)
                if largest <= 1 { one &+= ones[Self.quad(signed)] }
                if largest <= 2 { two &+= twos[27 * x + 9 * y + 3 * z + w] }
                four &+= fours[Self.pair(signed.x, signed.y)] &+ fours[Self.pair(signed.z, signed.w)]
            }
            if largest <= 7 { seven &+= sevens[8 * x + y] &+ sevens[8 * z + w] }
            if largest <= 12 { twelve &+= twelves[13 * x + y] &+ twelves[13 * z + w] }
            sixteen &+= sixteens[17 * min(16, x) + min(16, y)] &+ sixteens[17 * min(16, z) + min(16, w)]
            if largest > 15 { sixteen &+= Self.escapeLength(x) &+ Self.escapeLength(y) &+ Self.escapeLength(z) &+ Self.escapeLength(w) }
        }
        var result = SIMD16<Int32>(repeating: Self.unavailable)
        if largest == 0 { result[0] = 0 }
        for (index, (limit, sum)) in [(1, one), (2, two), (4, four), (7, seven), (12, twelve)].enumerated() where largest <= limit {
            result[2 * index + 1] = Int32(sum & 0xFFFF)
            result[2 * index + 2] = Int32(sum >> 16)
        }
        result[Self.escape] = Int32(sixteen & 0xFFFF)
        return result
    }

    private static func signed(_ level: SIMD4<Int32>, _ sign: SIMD4<Float>) -> SIMD4<Int32> { level.replacing(with: 0 &- level, where: sign .< 0) }

    private static func quad(_ signed: SIMD4<Int32>) -> Int { Int(40 + 27 * signed.x + 9 * signed.y + 3 * signed.z + signed.w) }

    private static func pair(_ first: Int32, _ second: Int32) -> Int { Int(40 + 9 * first + second) }

    private static func escapeWidth(_ level: Int) -> Int { Int.bitWidth - 1 - level.leadingZeroBitCount }

    private static func escapeLength(_ level: Int) -> UInt32 { level < 16 ? 0 : UInt32(2 * escapeWidth(level) - 3) }

    func silence(quads count: Int) -> SIMD16<Int32> {
        var result = SIMD16<Int32>(repeating: 0)
        for (index, table) in [ones, twos].enumerated() {
            let length = table[index == 0 ? 40 : 0]
            result[2 * index + 1] = Int32(length & 0xFFFF) * Int32(count)
            result[2 * index + 2] = Int32(length >> 16) * Int32(count)
        }
        for (index, length) in [fours[40], sevens[0], twelves[0], sixteens[0]].enumerated() {
            result[2 * index + 5] = Int32(length & 0xFFFF) * Int32(2 * count)
            result[2 * index + 6] = Int32(length >> 16) * Int32(2 * count)
        }
        for book in Self.escape + 1 ..< 16 { result[book] = Self.unavailable }
        return result
    }

    func sections(_ costs: [SIMD16<Int32>], isShort: Bool) -> (books: [Int], bits: Int) {
        let header: Int32 = isShort ? 7 : 9
        var state = SIMD16<Int32>(repeating: header)
        var origins: [(book: Int, opened: SIMDMask<SIMD16<Int32>>)] = []
        for (band, cost) in costs.enumerated() {
            if band > 0 {
                let best = Self.cheapest(state), opened = state[best] + header
                origins.append((best, state .> opened))
                state.replace(with: opened, where: state .> opened)
            }
            state &+= cost
        }
        var books = [Int](repeating: Self.cheapest(state), count: costs.count)
        for band in costs.indices.dropFirst().reversed() {
            books[band - 1] = origins[band - 1].opened[books[band]] ? origins[band - 1].book : books[band]
        }
        var (bits, length) = (0, 0)
        for band in costs.indices {
            bits += Int(costs[band][books[band]])
            length += 1
            if band + 1 == costs.count || books[band + 1] != books[band] {
                bits += isShort ? 7 + length / 7 * 3 : 9 + length / 31 * 5
                length = 0
            }
        }
        return (books, bits)
    }

    private static func cheapest(_ state: SIMD16<Int32>) -> Int { (0 ... escape).reduce(0) { state[$1] < state[$0] ? $1 : $0 } }

    func write(_ level: SIMD4<Int32>, signs: SIMD4<Float>, book: Int, to bits: inout AACBits) {
        let codes = AACCodebook.spectrum[book - 1].codes, signed = Self.signed(level, signs)
        switch book {
        case 1, 2: bits.write(code: codes[Self.quad(signed)])
        case 3, 4:
            bits.write(code: codes[Int(27 * level.x + 9 * level.y + 3 * level.z + level.w)])
            for index in 0 ..< 4 where level[index] > 0 { bits.write(signed[index] < 0 ? 1 : 0, 1) }
        case 5, 6:
            bits.write(code: codes[Self.pair(signed.x, signed.y)])
            bits.write(code: codes[Self.pair(signed.z, signed.w)])
        default:
            let base = book < 9 ? 8 : book < Self.escape ? 13 : 17
            for first in [0, 2] {
                bits.write(code: codes[base * min(16, Int(level[first])) + min(16, Int(level[first + 1]))])
                for index in first ... first + 1 where level[index] > 0 { bits.write(signed[index] < 0 ? 1 : 0, 1) }
                guard book == Self.escape else { continue }
                for index in first ... first + 1 where level[index] > 15 {
                    let size = Int(level[index]), width = Self.escapeWidth(size)
                    bits.write(1 << (width - 3) - 2, width - 3)
                    bits.write(size - 1 << width, width)
                }
            }
        }
    }
}
