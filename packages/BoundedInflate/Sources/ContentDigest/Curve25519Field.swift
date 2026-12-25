struct Curve25519Field: Equatable {
    static let zero = Curve25519Field(0)
    static let one = Curve25519Field(1)

    private static let limbMask: UInt64 = 1 << 51 - 1

    private var limb0, limb1, limb2, limb3, limb4: UInt64

    init(_ value: UInt64) {
        self.init(carrying: value, 0, 0, 0, 0)
    }

    init(words: [UInt64]) {
        self.init(w0: words[0], w1: words[1], w2: words[2], w3: words[3])
    }

    @inline(__always)
    init(w0: UInt64, w1: UInt64, w2: UInt64, w3: UInt64) {
        let mask = Self.limbMask
        self.init(carrying: w0 & mask,
                  (w0 >> 51 | w1 << 13) & mask,
                  (w1 >> 38 | w2 << 26) & mask,
                  (w2 >> 25 | w3 << 39) & mask,
                  w3 >> 12 & mask)
    }

    @inline(__always)
    private init(_ first: UInt64, _ second: UInt64, _ third: UInt64, _ fourth: UInt64, _ fifth: UInt64) {
        (limb0, limb1, limb2, limb3, limb4) = (first, second, third, fourth, fifth)
    }

    @inline(__always)
    private init(carrying first: UInt64, _ second: UInt64, _ third: UInt64, _ fourth: UInt64, _ fifth: UInt64) {
        let mask = Self.limbMask
        let second = second &+ (first &>> 51)
        let third = third &+ (second &>> 51)
        let fourth = fourth &+ (third &>> 51)
        let fifth = fifth &+ (fourth &>> 51)
        let r0 = (first & mask) &+ (fifth &>> 51) &* 19
        limb0 = r0 & mask
        limb1 = (second & mask) &+ (r0 &>> 51)
        limb2 = third & mask
        limb3 = fourth & mask
        limb4 = fifth & mask
    }

    @inline(__always)
    private var canonical: (UInt64, UInt64, UInt64, UInt64, UInt64) {
        let mask = Self.limbMask
        var l0 = limb0, l1 = limb1, l2 = limb2, l3 = limb3, l4 = limb4
        var c = l0 &>> 51; l0 &= mask; l1 &+= c
        c = l1 &>> 51; l1 &= mask; l2 &+= c
        c = l2 &>> 51; l2 &= mask; l3 &+= c
        c = l3 &>> 51; l3 &= mask; l4 &+= c
        c = l4 &>> 51; l4 &= mask; l0 &+= c &* 19
        c = l0 &>> 51; l0 &= mask; l1 &+= c
        let w0 = (l0 &+ 19) &>> 51
        let w1 = (l1 &+ w0) &>> 51
        let w2 = (l2 &+ w1) &>> 51
        let w3 = (l3 &+ w2) &>> 51
        let wraps = (l4 &+ w3) &>> 51
        let f0 = l0 &+ wraps &* 19
        let f1 = l1 &+ (f0 &>> 51)
        let f2 = l2 &+ (f1 &>> 51)
        let f3 = l3 &+ (f2 &>> 51)
        let f4 = l4 &+ (f3 &>> 51)
        return (f0 & mask, f1 & mask, f2 & mask, f3 & mask, f4 & mask)
    }

    var words: [UInt64] {
        let (l0, l1, l2, l3, l4) = canonical
        return [
            l0 | l1 &<< 51,
            l1 &>> 13 | l2 &<< 38,
            l2 &>> 26 | l3 &<< 25,
            l3 &>> 39 | l4 &<< 12,
        ]
    }

    var wordTuple: (UInt64, UInt64, UInt64, UInt64) {
        let (l0, l1, l2, l3, l4) = canonical
        return (
            l0 | l1 &<< 51,
            l1 &>> 13 | l2 &<< 38,
            l2 &>> 26 | l3 &<< 25,
            l3 &>> 39 | l4 &<< 12
        )
    }

    var isOdd: Bool { canonical.0 & 1 == 1 }
    var inverse: Curve25519Field { let (long, short) = powers; return long.squared(5) * short }
    var fourthRoot: Curve25519Field { powers.long.squared(2) * self }

    private var powers: (long: Curve25519Field, short: Curve25519Field) {
        let two = squared, nine = two.squared(2) * self, eleven = nine * two
        let ones5 = eleven.squared * nine, ones10 = ones5.squared(5) * ones5, ones20 = ones10.squared(10) * ones10
        let ones40 = ones20.squared(20) * ones20
        let ones50 = ones40.squared(10) * ones10
        let ones100 = ones50.squared(50) * ones50, ones200 = ones100.squared(100) * ones100
        return (ones200.squared(50) * ones50, eleven)
    }

    static func batchInverse(_ values: [Curve25519Field]) -> [Curve25519Field] {
        guard !values.isEmpty else { return [] }
        var prefixes = ContiguousArray<Curve25519Field>()
        prefixes.reserveCapacity(values.count)
        var acc = Curve25519Field.one
        for value in values {
            prefixes.append(acc)
            acc = acc * value
        }
        var inverseAcc = acc.inverse
        var result = [Curve25519Field](repeating: .zero, count: values.count)
        var index = values.count - 1
        while index >= 0 {
            result[index] = inverseAcc * prefixes[index]
            inverseAcc = inverseAcc * values[index]
            index -= 1
        }
        return result
    }

    func squared(_ count: Int) -> Curve25519Field {
        var result = self
        for _ in 0 ..< count { result = result.squared }
        return result
    }

    @inline(__always)
    var squared: Curve25519Field {
        let l0 = limb0, l1 = limb1, l2 = limb2, l3 = limb3, l4 = limb4
        let d0 = l0 &* 2, d1 = l1 &* 2, d2 = l2 &* 2, d3 = l3 &* 2
        let w3 = l3 &* 19, w4 = l4 &* 19

        var s0 = WideSum(l0, times: l0)
        s0.add(d1, times: w4)
        s0.add(d2, times: w3)

        var s1 = WideSum(d0, times: l1)
        s1.add(d2, times: w4)
        s1.add(l3, times: w3)

        var s2 = WideSum(d0, times: l2)
        s2.add(l1, times: l1)
        s2.add(d3, times: w4)

        var s3 = WideSum(d0, times: l3)
        s3.add(d1, times: l2)
        s3.add(l4, times: w4)

        var s4 = WideSum(d0, times: l4)
        s4.add(d1, times: l3)
        s4.add(l2, times: l2)

        return Self.reduce(s0, s1, s2, s3, s4)
    }

    @inline(__always)
    func scaled(bySmall multiplier: UInt64) -> Curve25519Field {
        let p0 = limb0.multipliedFullWidth(by: multiplier)
        let p1 = limb1.multipliedFullWidth(by: multiplier)
        let p2 = limb2.multipliedFullWidth(by: multiplier)
        let p3 = limb3.multipliedFullWidth(by: multiplier)
        let p4 = limb4.multipliedFullWidth(by: multiplier)
        let mask = Self.limbMask
        let c0 = p0.high &<< 13 | p0.low &>> 51
        let l0 = p0.low & mask
        let (s1Low, o1) = p1.low.addingReportingOverflow(c0)
        let s1High = p1.high &+ (o1 ? 1 : 0)
        let c1 = s1High &<< 13 | s1Low &>> 51
        let l1 = s1Low & mask
        let (s2Low, o2) = p2.low.addingReportingOverflow(c1)
        let s2High = p2.high &+ (o2 ? 1 : 0)
        let c2 = s2High &<< 13 | s2Low &>> 51
        let l2 = s2Low & mask
        let (s3Low, o3) = p3.low.addingReportingOverflow(c2)
        let s3High = p3.high &+ (o3 ? 1 : 0)
        let c3 = s3High &<< 13 | s3Low &>> 51
        let l3 = s3Low & mask
        let (s4Low, o4) = p4.low.addingReportingOverflow(c3)
        let s4High = p4.high &+ (o4 ? 1 : 0)
        let c4 = s4High &<< 13 | s4Low &>> 51
        let l4 = s4Low & mask
        let r0 = l0 &+ c4 &* 19
        return Curve25519Field(r0 & mask, l1 &+ (r0 &>> 51), l2, l3, l4)
    }

    @inline(__always)
    func replaced(by other: Curve25519Field, where mask: UInt64) -> Curve25519Field {
        Curve25519Field(
            limb0 ^ ((limb0 ^ other.limb0) & mask),
            limb1 ^ ((limb1 ^ other.limb1) & mask),
            limb2 ^ ((limb2 ^ other.limb2) & mask),
            limb3 ^ ((limb3 ^ other.limb3) & mask),
            limb4 ^ ((limb4 ^ other.limb4) & mask)
        )
    }

    @inline(__always)
    static func swap(_ first: inout Curve25519Field, _ second: inout Curve25519Field, where mask: UInt64) {
        let t0 = (first.limb0 ^ second.limb0) & mask; first.limb0 ^= t0; second.limb0 ^= t0
        let t1 = (first.limb1 ^ second.limb1) & mask; first.limb1 ^= t1; second.limb1 ^= t1
        let t2 = (first.limb2 ^ second.limb2) & mask; first.limb2 ^= t2; second.limb2 ^= t2
        let t3 = (first.limb3 ^ second.limb3) & mask; first.limb3 ^= t3; second.limb3 ^= t3
        let t4 = (first.limb4 ^ second.limb4) & mask; first.limb4 ^= t4; second.limb4 ^= t4
    }

    static func == (left: Curve25519Field, right: Curve25519Field) -> Bool {
        let a = left.canonical, b = right.canonical
        return a.0 == b.0 && a.1 == b.1 && a.2 == b.2 && a.3 == b.3 && a.4 == b.4
    }

    @inline(__always)
    static func + (left: Curve25519Field, right: Curve25519Field) -> Curve25519Field {
        Curve25519Field(carrying: left.limb0 &+ right.limb0, left.limb1 &+ right.limb1, left.limb2 &+ right.limb2,
                        left.limb3 &+ right.limb3, left.limb4 &+ right.limb4)
    }

    @inline(__always)
    static func - (left: Curve25519Field, right: Curve25519Field) -> Curve25519Field {
        let double = limbMask &* 2
        return Curve25519Field(carrying: left.limb0 &+ (double &- 36) &- right.limb0, left.limb1 &+ double &- right.limb1,
                               left.limb2 &+ double &- right.limb2, left.limb3 &+ double &- right.limb3,
                               left.limb4 &+ double &- right.limb4)
    }

    @inline(__always)
    func plus(_ other: Curve25519Field) -> Curve25519Field {
        Curve25519Field(limb0 &+ other.limb0, limb1 &+ other.limb1, limb2 &+ other.limb2, limb3 &+ other.limb3, limb4 &+ other.limb4)
    }

    @inline(__always)
    func minus(_ other: Curve25519Field) -> Curve25519Field {
        let double = Self.limbMask &* 2
        return Curve25519Field(limb0 &+ (double &- 36) &- other.limb0, limb1 &+ double &- other.limb1, limb2 &+ double &- other.limb2,
                               limb3 &+ double &- other.limb3, limb4 &+ double &- other.limb4)
    }

    @inline(__always)
    static func * (left: Curve25519Field, right: Curve25519Field) -> Curve25519Field {
        let a0 = left.limb0, a1 = left.limb1, a2 = left.limb2, a3 = left.limb3, a4 = left.limb4
        let b0 = right.limb0, b1 = right.limb1, b2 = right.limb2, b3 = right.limb3, b4 = right.limb4
        let w1 = b1 &* 19, w2 = b2 &* 19, w3 = b3 &* 19, w4 = b4 &* 19

        var s0 = WideSum(a0, times: b0)
        s0.add(a1, times: w4); s0.add(a2, times: w3); s0.add(a3, times: w2); s0.add(a4, times: w1)

        var s1 = WideSum(a0, times: b1)
        s1.add(a1, times: b0); s1.add(a2, times: w4); s1.add(a3, times: w3); s1.add(a4, times: w2)

        var s2 = WideSum(a0, times: b2)
        s2.add(a1, times: b1); s2.add(a2, times: b0); s2.add(a3, times: w4); s2.add(a4, times: w3)

        var s3 = WideSum(a0, times: b3)
        s3.add(a1, times: b2); s3.add(a2, times: b1); s3.add(a3, times: b0); s3.add(a4, times: w4)

        var s4 = WideSum(a0, times: b4)
        s4.add(a1, times: b3); s4.add(a2, times: b2); s4.add(a3, times: b1); s4.add(a4, times: b0)

        return Self.reduce(s0, s1, s2, s3, s4)
    }

    @inline(__always)
    private static func reduce(_ s0: WideSum, _ s1: WideSum, _ s2: WideSum, _ s3: WideSum, _ s4: WideSum) -> Curve25519Field {
        let mask = Self.limbMask
        var r1 = s1, r2 = s2, r3 = s3, r4 = s4
        let l0 = s0.low & mask
        r1.addCarry(s0.carry)
        let l1 = r1.low & mask
        r2.addCarry(r1.carry)
        let l2 = r2.low & mask
        r3.addCarry(r2.carry)
        let l3 = r3.low & mask
        r4.addCarry(r3.carry)
        let l4 = r4.low & mask
        let f0 = l0 &+ r4.carry &* 19
        return Curve25519Field(f0 & mask, l1 &+ (f0 &>> 51), l2, l3, l4)
    }

    private struct WideSum {
        var high: UInt64
        var low: UInt64

        @inline(__always)
        init(_ left: UInt64, times right: UInt64) {
            let product = left.multipliedFullWidth(by: right)
            high = product.high
            low = product.low
        }

        @inline(__always)
        var carry: UInt64 { high &<< 13 | low &>> 51 }

        @inline(__always)
        mutating func add(_ left: UInt64, times right: UInt64) {
            let product = left.multipliedFullWidth(by: right)
            let (sum, overflow) = low.addingReportingOverflow(product.low)
            low = sum
            high = high &+ product.high &+ (overflow ? 1 : 0)
        }

        @inline(__always)
        mutating func addCarry(_ value: UInt64) {
            let (sum, overflow) = low.addingReportingOverflow(value)
            low = sum
            high = high &+ (overflow ? 1 : 0)
        }
    }
}
