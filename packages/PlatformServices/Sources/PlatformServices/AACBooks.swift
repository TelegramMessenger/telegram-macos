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
    private static let farthestStep = 263
    private static let unavailable: Int32 = 1 << 20
    static let priceOfBit: Float = 1.386

    let steps = (0 ..< 256).map { Float(exp2(Double($0 - 100) / 4)) }
    let curvedScales = (0 ..< 256).map { Float(exp2(-3 * Double($0 - 100) / 16)) }
    private let powers = (0 ..< 8192).map { Float(pow(Double($0), 4.0 / 3)) }
    private let stepLengths = AACCodebook.factors.codes.map { Float($0 & 31) }
    private let stepPrices: [SIMD8<Float>]
    private let ones = Self.lengths(1, base: 3, isSigned: true)
    private let twos = Self.lengths(3, base: 3, isSigned: false)
    private let fours = Self.lengths(5, base: 9, isSigned: true)
    private let pairs: [SIMD4<UInt32>]
    private let silences: SIMD16<Int32>

    private init() {
        let sevens = Self.lengths(7, base: 8, isSigned: false), twelves = Self.lengths(9, base: 13, isSigned: false)
        let sixteens = Self.lengths(11, base: 17, isSigned: false)
        pairs = (0 ..< 17 * 17).map { pair in
            let (first, second) = pair.quotientAndRemainder(dividingBy: 17), largest = max(first, second)
            return SIMD4(largest < 8 ? sevens[8 * first + second] : 0, largest < 13 ? twelves[13 * first + second] : 0, sixteens[pair], 0)
        }
        var silences = SIMD16<Int32>.zero
        for (book, length) in [(1, ones[40]), (3, twos[0]), (5, 2 * fours[40]), (7, 2 * sevens[0]), (9, 2 * twelves[0]), (11, 2 * sixteens[0])] {
            silences[book] = Int32(length & 0xFFFF)
            if book < Self.escape { silences[book + 1] = Int32(length >> 16) }
        }
        self.silences = silences
        let lengths = stepLengths
        stepPrices = (-Self.farthestStep ... Self.farthestStep).map { step in
            var prices = SIMD8<Float>.zero
            for lane in 0 ..< 8 { prices[lane] = Self.priceOfBit * lengths[max(0, min(2 * Self.largestStep, step + lane + Self.largestStep))] }
            return prices
        }
    }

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

    @inline(__always)
    func power(_ level: SIMD4<Int32>) -> SIMD4<Float> {
        SIMD4(powers[Int(level.x)], powers[Int(level.y)], powers[Int(level.z)], powers[Int(level.w)])
    }

    func stepLength(from last: Int, to next: Int) -> Float { stepLengths[max(0, min(2 * Self.largestStep, next - last + Self.largestStep))] }

    @inline(__always)
    func stepPrices(from last: Int, to next: Int) -> SIMD8<Float> { stepPrices[next - last + Self.farthestStep] }

    func stepBits(from last: Int, to next: Int) -> Int { Int(stepLength(from: last, to: next)) }

    struct Lengths {
        fileprivate var pairs = SIMD4<UInt32>.zero
        fileprivate var one: UInt32 = 0, two: UInt32 = 0, four: UInt32 = 0
    }

    @inline(__always)
    func add(_ level: SIMD4<Int32>, sign: SIMD4<Float>, largest: Int, to lengths: inout Lengths) {
        let short = largest > 16 ? level.replacing(with: 16, where: level .> 16) : level
        lengths.pairs &+= pairs[Int(17 &* short.x &+ short.y)] &+ pairs[Int(17 &* short.z &+ short.w)]
        if largest > 15 {
            lengths.pairs.z &+= Self.escapeLength(Int(level.x)) &+ Self.escapeLength(Int(level.y)) &+ Self.escapeLength(Int(level.z)) &+ Self.escapeLength(Int(level.w))
        }
        guard largest <= 4 else { return }
        let signed = Self.signed(level, sign)
        lengths.four &+= fours[Self.pair(signed.x, signed.y)] &+ fours[Self.pair(signed.z, signed.w)]
        if largest <= 2 { lengths.two &+= twos[Int(27 &* level.x &+ 9 &* level.y &+ 3 &* level.z &+ level.w)] }
        if largest <= 1 { lengths.one &+= ones[Self.quad(signed)] }
    }

    func costs(largest: Int, lengths: Lengths) -> SIMD16<Int32> {
        var result = SIMD16<Int32>(repeating: Self.unavailable)
        if largest == 0 { result[0] = 0 }
        if largest <= 1 { (result[1], result[2]) = Self.halves(lengths.one) }
        if largest <= 2 { (result[3], result[4]) = Self.halves(lengths.two) }
        if largest <= 4 { (result[5], result[6]) = Self.halves(lengths.four) }
        if largest <= 7 { (result[7], result[8]) = Self.halves(lengths.pairs.x) }
        if largest <= 12 { (result[9], result[10]) = Self.halves(lengths.pairs.y) }
        result[Self.escape] = Int32(lengths.pairs.z & 0xFFFF)
        return result
    }

    @inline(__always)
    private static func halves(_ sum: UInt32) -> (Int32, Int32) { (Int32(sum & 0xFFFF), Int32(sum >> 16)) }

    private static func signed(_ level: SIMD4<Int32>, _ sign: SIMD4<Float>) -> SIMD4<Int32> { level.replacing(with: 0 &- level, where: sign .< 0) }

    private static func quad(_ signed: SIMD4<Int32>) -> Int { Int(40 + 27 * signed.x + 9 * signed.y + 3 * signed.z + signed.w) }

    private static func pair(_ first: Int32, _ second: Int32) -> Int { Int(40 + 9 * first + second) }

    private static func escapeWidth(_ level: Int) -> Int { Int.bitWidth - 1 - level.leadingZeroBitCount }

    private static func escapeLength(_ level: Int) -> UInt32 { level < 16 ? 0 : UInt32(2 * escapeWidth(level) - 3) }

    func silence(quads count: Int) -> SIMD16<Int32> {
        var result = silences &* Int32(count)
        for book in Self.escape + 1 ..< 16 { result[book] = Self.unavailable }
        return result
    }

    func sections(_ costs: [SIMD16<Int32>], isShort: Bool) -> (books: [Int], bits: Int) {
        guard !costs.isEmpty else { return ([], 0) }
        let header: Int32 = isShort ? 7 : 9
        var state = Self.lanes &+ header << 4
        var states: [(before: SIMD16<Int32>, least: Int32)] = []
        states.reserveCapacity(costs.count)
        for (band, cost) in costs.enumerated() {
            if band > 0 {
                let least = Self.least(state), opened = Self.lanes &+ (least & ~15 &+ header << 4)
                states.append((state, least))
                state.replace(with: opened, where: state .> opened)
            }
            state &+= cost &<< 4
        }
        var books = [Int](repeating: Int(Self.least(state) & 15), count: costs.count)
        for band in costs.indices.dropFirst().reversed() {
            let (before, least) = states[band - 1], book = books[band]
            books[band - 1] = before[book] >> 4 > least >> 4 + header ? Int(least & 15) : book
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

    private static let lanes = SIMD16<Int32>(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15)

    @inline(__always)
    static func least(_ state: SIMD16<Int32>) -> Int32 {
        let eight = state.lowHalf.replacing(with: state.highHalf, where: state.highHalf .< state.lowHalf)
        let four = eight.lowHalf.replacing(with: eight.highHalf, where: eight.highHalf .< eight.lowHalf)
        return min(min(four.x, four.y), min(four.z, four.w))
    }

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
