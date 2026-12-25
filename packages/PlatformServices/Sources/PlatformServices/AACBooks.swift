import Foundation

struct AACBits {
    private(set) var bytes: [UInt8] = []
    private var held: UInt64 = 0
    private var width = 0

    init(capacity: Int = 0) {
        if capacity > 0 { bytes.reserveCapacity(capacity) }
    }

    mutating func reset() {
        bytes.removeAll(keepingCapacity: true)
        held = 0
        width = 0
    }

    @inline(__always)
    mutating func write(_ value: Int, _ size: Int) {
        held = held << UInt64(size) | UInt64(value)
        width += size
        if width >= 32 {
            let word = held >> UInt64(width - 32)
            bytes.append(UInt8(truncatingIfNeeded: word >> 24))
            bytes.append(UInt8(truncatingIfNeeded: word >> 16))
            bytes.append(UInt8(truncatingIfNeeded: word >> 8))
            bytes.append(UInt8(truncatingIfNeeded: word))
            width -= 32
        }
    }

    @inline(__always)
    mutating func write(code: UInt32) { write(Int(code >> 5), Int(code & 31)) }

    mutating func align() {
        while width >= 8 {
            width -= 8
            bytes.append(UInt8(truncatingIfNeeded: held >> UInt64(width)))
        }
        if width > 0 {
            bytes.append(UInt8(truncatingIfNeeded: held << UInt64(8 - width)))
            width = 0
        }
    }
}

final class AACBooks {
    static let shared = AACBooks()
    static let largestStep = 60
    private static let escape = 11
    private static let farthestStep = 263
    static let unavailable: UInt16 = 60_000
    static let priceOfBit: Float = 1.386
    static let rounding: Float = 0.4054
    private static let wholeNumbers: Float = 8_388_608
    private static let maskLargest1 = SIMD16<UInt16>(unavailable, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, unavailable, unavailable, unavailable, unavailable)

    let steps: ContiguousArray<Float>
    let curvedScales: ContiguousArray<Float>
    let powers: ContiguousArray<Float>
    let power2 = Float(pow(2.0, 4.0 / 3))
    let power3 = Float(pow(3.0, 4.0 / 3))
    let power4 = Float(pow(4.0, 4.0 / 3))
    let factorCodes: ContiguousArray<UInt32>
    private let spectrumCodes: ContiguousArray<ContiguousArray<UInt32>>
    private let stepLengths: ContiguousArray<Float>
    private let stepPrices: ContiguousArray<SIMD8<Float>>
    private let ones: ContiguousArray<UInt32>
    private let twos: ContiguousArray<UInt32>
    private let fours: ContiguousArray<UInt32>
    private let pairs: ContiguousArray<SIMD4<UInt32>>
    private let signedPairs: ContiguousArray<SIMD8<UInt16>>
    private let quadOne: ContiguousArray<SIMD16<UInt16>>
    private let sixteens: ContiguousArray<UInt32>
    private let silences: SIMD16<UInt16>

    private init() {
        steps = ContiguousArray((0 ..< 256).map { Float(exp2(Double($0 - 100) / 4)) })
        curvedScales = ContiguousArray((0 ..< 256).map { Float(exp2(-3 * Double($0 - 100) / 16)) })
        powers = ContiguousArray((0 ..< 8192).map { Float(pow(Double($0), 4.0 / 3)) })
        factorCodes = ContiguousArray(AACCodebook.factors.codes)
        spectrumCodes = ContiguousArray(AACCodebook.spectrum.map { ContiguousArray($0.codes) })
        let stepLengths = ContiguousArray(AACCodebook.factors.codes.map { Float($0 & 31) })
        self.stepLengths = stepLengths
        let ones = ContiguousArray(Self.lengths(1, base: 3, isSigned: true))
        let twosRaw = Self.lengths(3, base: 3, isSigned: false)
        var twos = ContiguousArray<UInt32>(repeating: 0, count: 128)
        for i in twosRaw.indices { twos[i] = twosRaw[i] }
        let fours = ContiguousArray(Self.lengths(5, base: 9, isSigned: true))
        let sevens = Self.lengths(7, base: 8, isSigned: false)
        let twelves = Self.lengths(9, base: 13, isSigned: false)
        let sixteensRaw = Self.lengths(11, base: 17, isSigned: false)
        var sixteens = ContiguousArray<UInt32>(repeating: 0, count: 512)
        for i in sixteensRaw.indices { sixteens[i] = sixteensRaw[i] & 0xFFFF }
        self.ones = ones
        self.twos = twos
        self.fours = fours
        self.sixteens = sixteens
        var pairs = ContiguousArray<SIMD4<UInt32>>(repeating: .zero, count: 512)
        for pair in 0 ..< 17 * 17 {
            let (first, second) = pair.quotientAndRemainder(dividingBy: 17), largest = max(first, second)
            pairs[pair] = SIMD4(largest < 8 ? sevens[8 * first + second] : 0, largest < 13 ? twelves[13 * first + second] : 0, sixteensRaw[pair], 0)
        }
        self.pairs = pairs
        var signedPairs = ContiguousArray<SIMD8<UInt16>>(repeating: .zero, count: 128)
        for sx in -4 ... 4 {
            let ax = abs(sx)
            for sy in -4 ... 4 {
                let ay = abs(sy)
                let idx = 40 + 9 * sx + sy
                let p = pairs[17 * ax + ay]
                let f = fours[idx]
                let (b5, b6) = Self.halves(f)
                let (b7, b8) = Self.halves(p.x)
                let (b9, b10) = Self.halves(p.y)
                signedPairs[idx] = SIMD8(b5, b6, b7, b8, b9, b10, UInt16(truncatingIfNeeded: p.z), 0)
            }
        }
        self.signedPairs = signedPairs
        var quadOne = ContiguousArray<SIMD16<UInt16>>(repeating: .zero, count: 128)
        for sx in -1 ... 1 {
            let ax = abs(sx)
            for sy in -1 ... 1 {
                let ay = abs(sy)
                let p0 = signedPairs[40 + 9 * sx + sy]
                for sz in -1 ... 1 {
                    let az = abs(sz)
                    for sw in -1 ... 1 {
                        let aw = abs(sw)
                        let p1 = signedPairs[40 + 9 * sz + sw]
                        let combined = p0 &+ p1
                        let idx = 40 + 27 * sx + 9 * sy + 3 * sz + sw
                        let two = twos[27 * ax + 9 * ay + 3 * az + aw]
                        let one = ones[idx]
                        var entry = SIMD16<UInt16>.zero
                        (entry[1], entry[2]) = Self.halves(one)
                        (entry[3], entry[4]) = Self.halves(two)
                        entry[5] = combined[0]
                        entry[6] = combined[1]
                        entry[7] = combined[2]
                        entry[8] = combined[3]
                        entry[9] = combined[4]
                        entry[10] = combined[5]
                        entry[11] = combined[6]
                        quadOne[idx] = entry
                    }
                }
            }
        }
        self.quadOne = quadOne
        var silences = SIMD16<UInt16>.zero
        for (book, length) in [(1, ones[40]), (3, twos[0]), (5, 2 * fours[40]), (7, 2 * sevens[0]), (9, 2 * twelves[0]), (11, 2 * sixteensRaw[0])] {
            silences[book] = UInt16(length & 0xFFFF)
            if book < Self.escape { silences[book + 1] = UInt16(length >> 16) }
        }
        self.silences = silences
        var stepPrices = ContiguousArray<SIMD8<Float>>(repeating: .zero, count: 1024)
        for step in -Self.farthestStep ... Self.farthestStep {
            var prices = SIMD8<Float>.zero
            for lane in 0 ..< 8 { prices[lane] = Self.priceOfBit * stepLengths[max(0, min(2 * Self.largestStep, step + lane + Self.largestStep))] }
            stepPrices[step + Self.farthestStep] = prices
        }
        self.stepPrices = stepPrices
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
    func stepLength(from last: Int, to next: Int) -> Float { stepLengths[max(0, min(2 * Self.largestStep, next - last + Self.largestStep))] }

    @inline(__always)
    func stepBits(from last: Int, to next: Int) -> Int { Int(stepLength(from: last, to: next)) }

    @inline(__always)
    func transition(totals: SIMD8<Float>, from lastLowest: Int, to lowest: Int, origins: inout SIMD8<UInt8>) -> SIMD8<Float> {
        let base = lowest - lastLowest + Self.farthestStep
        var next = totals[0] + stepPrices[base & 1023]
        var orig = SIMD8<Int32>.zero
        let t1 = totals[1] + stepPrices[(base - 1) & 1023]
        let m1 = t1 .< next
        next.replace(with: t1, where: m1)
        orig.replace(with: 1, where: m1)
        let t2 = totals[2] + stepPrices[(base - 2) & 1023]
        let m2 = t2 .< next
        next.replace(with: t2, where: m2)
        orig.replace(with: 2, where: m2)
        let t3 = totals[3] + stepPrices[(base - 3) & 1023]
        let m3 = t3 .< next
        next.replace(with: t3, where: m3)
        orig.replace(with: 3, where: m3)
        let t4 = totals[4] + stepPrices[(base - 4) & 1023]
        let m4 = t4 .< next
        next.replace(with: t4, where: m4)
        orig.replace(with: 4, where: m4)
        let t5 = totals[5] + stepPrices[(base - 5) & 1023]
        let m5 = t5 .< next
        next.replace(with: t5, where: m5)
        orig.replace(with: 5, where: m5)
        origins = SIMD8<UInt8>(truncatingIfNeeded: orig)
        return next
    }

    func measure(quads: borrowing ContiguousArray<AACQuad>, start: Int, end: Int, factor: Int, peak: Float, energy: Float, noisePrice: inout SIMD2<Float>, bandCosts: inout SIMD16<UInt16>) {
        let step = steps[factor & 255], scale = curvedScales[factor & 255]
        let largest = Int(peak * scale + Self.rounding)
        if largest == 0 {
            noisePrice = SIMD2(energy, 0)
            bandCosts = silence(quads: end - start)
            return
        }
        precondition(start >= 0 && end <= quads.count)
        var noise = SIMD4<Float>.zero
        if largest == 1 {
            var sums = Self.maskLargest1
            for index in start ..< end {
                let quad = quads[index]
                let isOne = quad.curved * scale + Self.rounding .>= 1
                let error = quad.size - SIMD4<Float>.zero.replacing(with: step, where: isOne)
                noise += error * error
                let idx = 40 &+ Int(SIMD4<Int32>.zero.replacing(with: quad.quadWeight, where: isOne).wrappedSum())
                sums &+= quadOne[idx & 127]
            }
            bandCosts = sums
        } else if largest == 2 {
            var pairSums = SIMD8<UInt16>.zero
            var twoSum: UInt32 = 0
            let step2 = step * power2
            for index in start ..< end {
                let quad = quads[index]
                let value = quad.curved * scale + Self.rounding
                let isOne = value .>= 1
                let isTwo = value .>= 2
                let level = SIMD4<Int32>.zero.replacing(with: 1, where: isOne).replacing(with: 2, where: isTwo)
                let recon = SIMD4<Float>.zero.replacing(with: step, where: isOne).replacing(with: step2, where: isTwo)
                let error = quad.size - recon
                noise += error * error
                let signed = level &* quad.sign
                pairSums &+= signedPairs[Self.pair(signed.x, signed.y) & 127] &+ signedPairs[Self.pair(signed.z, signed.w) & 127]
                twoSum &+= twos[Int(27 &* level.x &+ 9 &* level.y &+ 3 &* level.z &+ level.w) & 127]
            }
            var result = SIMD16<UInt16>(repeating: Self.unavailable)
            (result[3], result[4]) = Self.halves(twoSum)
            result[5] = pairSums[0]; result[6] = pairSums[1]
            result[7] = pairSums[2]; result[8] = pairSums[3]
            result[9] = pairSums[4]; result[10] = pairSums[5]
            result[11] = pairSums[6]
            bandCosts = result
        } else if largest <= 4 {
            var pairSums = SIMD8<UInt16>.zero
            let step2 = step * power2
            let step3 = step * power3
            if largest == 3 {
                for index in start ..< end {
                    let quad = quads[index]
                    let value = quad.curved * scale + Self.rounding
                    let g1 = value .>= 1
                    let g2 = value .>= 2
                    let g3 = value .>= 3
                    let level = SIMD4<Int32>.zero.replacing(with: 1, where: g1).replacing(with: 2, where: g2).replacing(with: 3, where: g3)
                    let recon = SIMD4<Float>.zero.replacing(with: step, where: g1).replacing(with: step2, where: g2).replacing(with: step3, where: g3)
                    let error = quad.size - recon
                    noise += error * error
                    let signed = level &* quad.sign
                    pairSums &+= signedPairs[Self.pair(signed.x, signed.y) & 127] &+ signedPairs[Self.pair(signed.z, signed.w) & 127]
                }
            } else {
                let step4 = step * power4
                for index in start ..< end {
                    let quad = quads[index]
                    let value = quad.curved * scale + Self.rounding
                    let g1 = value .>= 1
                    let g2 = value .>= 2
                    let g3 = value .>= 3
                    let g4 = value .>= 4
                    let level = SIMD4<Int32>.zero.replacing(with: 1, where: g1).replacing(with: 2, where: g2).replacing(with: 3, where: g3).replacing(with: 4, where: g4)
                    let recon = SIMD4<Float>.zero.replacing(with: step, where: g1).replacing(with: step2, where: g2).replacing(with: step3, where: g3).replacing(with: step4, where: g4)
                    let error = quad.size - recon
                    noise += error * error
                    let signed = level &* quad.sign
                    pairSums &+= signedPairs[Self.pair(signed.x, signed.y) & 127] &+ signedPairs[Self.pair(signed.z, signed.w) & 127]
                }
            }
            var result = SIMD16<UInt16>(repeating: Self.unavailable)
            result[5] = pairSums[0]; result[6] = pairSums[1]
            result[7] = pairSums[2]; result[8] = pairSums[3]
            result[9] = pairSums[4]; result[10] = pairSums[5]
            result[11] = pairSums[6]
            bandCosts = result
        } else if largest <= 12 {
            var pairSums = SIMD4<UInt32>.zero
            for index in start ..< end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                let power = SIMD4(powers[Int(level.x) & 8191], powers[Int(level.y) & 8191], powers[Int(level.z) & 8191], powers[Int(level.w) & 8191])
                let error = quad.size - step * power
                noise += error * error
                pairSums &+= pairs[Int(17 &* level.x &+ level.y) & 511] &+ pairs[Int(17 &* level.z &+ level.w) & 511]
            }
            bandCosts = Self.makeCosts(largest: largest, pairSums: pairSums, fourSum: 0, twoSum: 0, oneSum: 0)
        } else if largest <= 15 {
            var escapeSum: UInt32 = 0
            for index in start ..< end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                let power = SIMD4(powers[Int(level.x) & 8191], powers[Int(level.y) & 8191], powers[Int(level.z) & 8191], powers[Int(level.w) & 8191])
                let error = quad.size - step * power
                noise += error * error
                escapeSum &+= sixteens[Int(17 &* level.x &+ level.y) & 511] &+ sixteens[Int(17 &* level.z &+ level.w) & 511]
            }
            bandCosts = Self.makeEscapeOnlyCosts(escapeSum)
        } else {
            var escapeSum: UInt32 = 0
            for index in start ..< end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                let power = SIMD4(powers[Int(level.x) & 8191], powers[Int(level.y) & 8191], powers[Int(level.z) & 8191], powers[Int(level.w) & 8191])
                let error = quad.size - step * power
                noise += error * error
                let short = level.replacing(with: 16, where: level .> 16)
                escapeSum &+= sixteens[Int(17 &* short.x &+ short.y) & 511] &+ sixteens[Int(17 &* short.z &+ short.w) & 511]
                escapeSum &+= Self.escapeLength(Int(level.x)) &+ Self.escapeLength(Int(level.y)) &+ Self.escapeLength(Int(level.z)) &+ Self.escapeLength(Int(level.w))
            }
            bandCosts = Self.makeEscapeOnlyCosts(escapeSum)
        }
        noisePrice = SIMD2(noise.sum(), Self.priceOfBit * Float(Self.least16(bandCosts)))
    }

    @inline(__always)
    static func level(_ quad: AACQuad, _ scale: Float) -> SIMD4<Int32> {
        let value = quad.curved * scale + Self.rounding, shifted = value + Self.wholeNumbers
        let bits = SIMD4(shifted.x.bitPattern, shifted.y.bitPattern, shifted.z.bitPattern, shifted.w.bitPattern)
        let nearest = SIMD4<Int32>(truncatingIfNeeded: bits & 0x7f_ffff)
        return nearest.replacing(with: nearest &- 1, where: shifted - Self.wholeNumbers .> value)
    }

    @inline(__always)
    private static func makeCosts(largest: Int, pairSums: SIMD4<UInt32>, fourSum: UInt32, twoSum: UInt32, oneSum: UInt32) -> SIMD16<UInt16> {
        var result = SIMD16<UInt16>(repeating: Self.unavailable)
        if largest == 0 { result[0] = 0 }
        if largest <= 1 { (result[1], result[2]) = Self.halves(oneSum) }
        if largest <= 2 { (result[3], result[4]) = Self.halves(twoSum) }
        if largest <= 4 { (result[5], result[6]) = Self.halves(fourSum) }
        if largest <= 7 { (result[7], result[8]) = Self.halves(pairSums.x) }
        if largest <= 12 { (result[9], result[10]) = Self.halves(pairSums.y) }
        result[Self.escape] = UInt16(truncatingIfNeeded: pairSums.z)
        return result
    }

    @inline(__always)
    private static func makeEscapeOnlyCosts(_ sum: UInt32) -> SIMD16<UInt16> {
        var result = SIMD16<UInt16>(repeating: Self.unavailable)
        result[Self.escape] = UInt16(truncatingIfNeeded: sum)
        return result
    }

    @inline(__always)
    private static func halves(_ sum: UInt32) -> (UInt16, UInt16) { (UInt16(truncatingIfNeeded: sum), UInt16(truncatingIfNeeded: sum >> 16)) }

    @inline(__always)
    static func quad(_ signed: SIMD4<Int32>) -> Int { Int(40 &+ 27 &* signed.x &+ 9 &* signed.y &+ 3 &* signed.z &+ signed.w) }

    @inline(__always)
    static func pair(_ first: Int32, _ second: Int32) -> Int { Int(40 &+ 9 &* first &+ second) }

    @inline(__always)
    static func escapeWidth(_ level: Int) -> Int { Int.bitWidth - 1 - level.leadingZeroBitCount }

    @inline(__always)
    static func escapeLength(_ level: Int) -> UInt32 { level < 16 ? 0 : UInt32(2 * escapeWidth(level) - 3) }

    @inline(__always)
    func silence(quads count: Int) -> SIMD16<UInt16> {
        var result = silences &* UInt16(truncatingIfNeeded: count)
        result[12] = Self.unavailable
        result[13] = Self.unavailable
        result[14] = Self.unavailable
        result[15] = Self.unavailable
        return result
    }

    private static let lanes0 = SIMD4<Int32>(0, 1, 2, 3)
    private static let lanes1 = SIMD4<Int32>(4, 5, 6, 7)
    private static let lanes2 = SIMD4<Int32>(8, 9, 10, 11)
    private static let maskBits0 = SIMD4<UInt32>(1, 2, 4, 8)
    private static let maskBits1 = SIMD4<UInt32>(16, 32, 64, 128)
    private static let maskBits2 = SIMD4<UInt32>(256, 512, 1024, 2048)

    func sections(_ costs: borrowing ContiguousArray<SIMD16<UInt16>>, isShort: Bool, states: inout ContiguousArray<UInt32>, books: inout ContiguousArray<Int>) -> Int {
        let count = costs.count
        guard count > 0 else {
            books.removeAll(keepingCapacity: true)
            return 0
        }
        let headerShift: Int32 = (isShort ? 7 : 9) << 4
        if states.count < count {
            states = ContiguousArray<UInt32>(repeating: 0, count: count)
        }
        if books.count < count {
            books = ContiguousArray<Int>(repeating: 0, count: count)
        }
        precondition(count <= costs.count && count <= states.count && count <= books.count)
        let c0 = costs[0]
        var s0 = Self.lanes0 &+ headerShift &+ (SIMD4<Int32>(Int32(c0[0]), Int32(c0[1]), Int32(c0[2]), Int32(c0[3])) &<< 4)
        var s1 = Self.lanes1 &+ headerShift &+ (SIMD4<Int32>(Int32(c0[4]), Int32(c0[5]), Int32(c0[6]), Int32(c0[7])) &<< 4)
        var s2 = Self.lanes2 &+ headerShift &+ (SIMD4<Int32>(Int32(c0[8]), Int32(c0[9]), Int32(c0[10]), Int32(c0[11])) &<< 4)
        for band in 1 ..< count {
            let m01 = pointwiseMin(s0, s1)
            let m = pointwiseMin(m01, s2)
            let least = min(min(m.x, m.y), min(m.z, m.w))
            let base = (least & ~15) &+ headerShift
            let o0 = Self.lanes0 &+ base
            let o1 = Self.lanes1 &+ base
            let o2 = Self.lanes2 &+ base
            let sw0 = s0 .> o0
            let sw1 = s1 .> o1
            let sw2 = s2 .> o2
            let mask0 = SIMD4<UInt32>.zero.replacing(with: Self.maskBits0, where: sw0)
            let mask1 = SIMD4<UInt32>.zero.replacing(with: Self.maskBits1, where: sw1)
            let mask2 = SIMD4<UInt32>.zero.replacing(with: Self.maskBits2, where: sw2)
            let mask = (mask0 | mask1 | mask2).wrappedSum()
            states[band - 1] = mask | (UInt32(least & 15) << 16)
            s0.replace(with: o0, where: sw0)
            s1.replace(with: o1, where: sw1)
            s2.replace(with: o2, where: sw2)
            let c = costs[band]
            s0 &+= SIMD4<Int32>(Int32(c[0]), Int32(c[1]), Int32(c[2]), Int32(c[3])) &<< 4
            s1 &+= SIMD4<Int32>(Int32(c[4]), Int32(c[5]), Int32(c[6]), Int32(c[7])) &<< 4
            s2 &+= SIMD4<Int32>(Int32(c[8]), Int32(c[9]), Int32(c[10]), Int32(c[11])) &<< 4
        }
        let fm01 = pointwiseMin(s0, s1)
        let fm = pointwiseMin(fm01, s2)
        var current = Int(min(min(fm.x, fm.y), min(fm.z, fm.w)) & 15)
        books[count - 1] = current
        var bits = Int(costs[count - 1][current])
        var length = 1
        var band = count - 1
        while band > 0 {
            let packed = states[band - 1]
            let prev = ((packed >> current) & 1) != 0 ? Int(packed >> 16) : current
            band -= 1
            books[band] = prev
            bits += Int(costs[band][prev])
            if prev == current {
                length += 1
            } else {
                if isShort {
                    bits += 7 + (length < 7 ? 0 : (length < 14 ? 3 : length / 7 * 3))
                } else {
                    bits += 9 + (length < 31 ? 0 : (length < 62 ? 5 : length / 31 * 5))
                }
                length = 1
                current = prev
            }
        }
        if isShort {
            bits += 7 + (length < 7 ? 0 : (length < 14 ? 3 : length / 7 * 3))
        } else {
            bits += 9 + (length < 31 ? 0 : (length < 62 ? 5 : length / 31 * 5))
        }
        return bits
    }

    @inline(__always)
    static func least16(_ state: SIMD16<UInt16>) -> UInt16 {
        let eight = pointwiseMin(state.lowHalf, state.highHalf)
        let four = pointwiseMin(eight.lowHalf, eight.highHalf)
        return min(min(four.x, four.y), min(four.z, four.w))
    }

    @inline(__always)
    private static func writeUnsignedPair(_ a: Int32, _ b: Int32, signA: Int32, signB: Int32, base: Int, codes: borrowing ContiguousArray<UInt32>, escape: Bool, to bits: inout AACBits) {
        let ca = a > 16 ? 16 : Int(a)
        let cb = b > 16 ? 16 : Int(b)
        bits.write(code: codes[base * ca + cb])
        if a > 0 { bits.write(signA < 0 ? 1 : 0, 1) }
        if b > 0 { bits.write(signB < 0 ? 1 : 0, 1) }
        if escape {
            if a > 15 {
                let size = Int(a), width = Self.escapeWidth(size)
                bits.write(1 << (width - 3) - 2, width - 3)
                bits.write(size - 1 << width, width)
            }
            if b > 15 {
                let size = Int(b), width = Self.escapeWidth(size)
                bits.write(1 << (width - 3) - 2, width - 3)
                bits.write(size - 1 << width, width)
            }
        }
    }

    func writeBand(quads: borrowing ContiguousArray<AACQuad>, start: Int, end: Int, scale: Float, book: Int, isSilent: Bool, to bits: inout AACBits) {
        let codes = spectrumCodes[book - 1]
        if isSilent {
            switch book {
            case 1, 2:
                let zero = codes[40]
                var index = start
                while index < end { bits.write(code: zero); index &+= 1 }
            case 3, 4:
                let zero = codes[0]
                var index = start
                while index < end { bits.write(code: zero); index &+= 1 }
            case 5, 6:
                let zero = codes[40]
                var index = start
                while index < end {
                    bits.write(code: zero)
                    bits.write(code: zero)
                    index &+= 1
                }
            default:
                let zero = codes[0]
                var index = start
                while index < end {
                    bits.write(code: zero)
                    bits.write(code: zero)
                    index &+= 1
                }
            }
            return
        }
        precondition(start >= 0 && end <= quads.count)
        switch book {
        case 1, 2:
            var index = start
            while index < end {
                let quad = quads[index]
                let signed = Self.level(quad, scale) &* quad.sign
                bits.write(code: codes[Self.quad(signed)])
                index &+= 1
            }
        case 3, 4:
            var index = start
            while index < end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                bits.write(code: codes[Int(27 &* level.x &+ 9 &* level.y &+ 3 &* level.z &+ level.w)])
                if level.x > 0 { bits.write(quad.sign.x < 0 ? 1 : 0, 1) }
                if level.y > 0 { bits.write(quad.sign.y < 0 ? 1 : 0, 1) }
                if level.z > 0 { bits.write(quad.sign.z < 0 ? 1 : 0, 1) }
                if level.w > 0 { bits.write(quad.sign.w < 0 ? 1 : 0, 1) }
                index &+= 1
            }
        case 5, 6:
            var index = start
            while index < end {
                let quad = quads[index]
                let signed = Self.level(quad, scale) &* quad.sign
                bits.write(code: codes[Self.pair(signed.x, signed.y)])
                bits.write(code: codes[Self.pair(signed.z, signed.w)])
                index &+= 1
            }
        case 7, 8:
            var index = start
            while index < end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                Self.writeUnsignedPair(level.x, level.y, signA: quad.sign.x, signB: quad.sign.y, base: 8, codes: codes, escape: false, to: &bits)
                Self.writeUnsignedPair(level.z, level.w, signA: quad.sign.z, signB: quad.sign.w, base: 8, codes: codes, escape: false, to: &bits)
                index &+= 1
            }
        case 9, 10:
            var index = start
            while index < end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                Self.writeUnsignedPair(level.x, level.y, signA: quad.sign.x, signB: quad.sign.y, base: 13, codes: codes, escape: false, to: &bits)
                Self.writeUnsignedPair(level.z, level.w, signA: quad.sign.z, signB: quad.sign.w, base: 13, codes: codes, escape: false, to: &bits)
                index &+= 1
            }
        default:
            var index = start
            while index < end {
                let quad = quads[index]
                let level = Self.level(quad, scale)
                Self.writeUnsignedPair(level.x, level.y, signA: quad.sign.x, signB: quad.sign.y, base: 17, codes: codes, escape: true, to: &bits)
                Self.writeUnsignedPair(level.z, level.w, signA: quad.sign.z, signB: quad.sign.w, base: 17, codes: codes, escape: true, to: &bits)
                index &+= 1
            }
        }
    }
}
