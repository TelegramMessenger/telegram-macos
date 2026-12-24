struct Curve25519Field: Equatable {
    static let zero = Curve25519Field(0)
    static let one = Curve25519Field(1)

    private static let limbMask: UInt64 = 1 << 51 - 1

    private let limb0, limb1, limb2, limb3, limb4: UInt64

    init(_ value: UInt64) {
        self.init(carrying: value, 0, 0, 0, 0)
    }

    init(words: [UInt64]) {
        let mask = Self.limbMask
        self.init(carrying: words[0] & mask,
                  (words[0] >> 51 | words[1] << 13) & mask,
                  (words[1] >> 38 | words[2] << 26) & mask,
                  (words[2] >> 25 | words[3] << 39) & mask,
                  words[3] >> 12 & mask)
    }

    private init(_ first: UInt64, _ second: UInt64, _ third: UInt64, _ fourth: UInt64, _ fifth: UInt64) {
        (limb0, limb1, limb2, limb3, limb4) = (first, second, third, fourth, fifth)
    }

    private init(folding carry: UInt64, _ first: UInt64, _ second: UInt64, _ third: UInt64, _ fourth: UInt64, _ fifth: UInt64) {
        let first = first &+ carry &* 19
        self.init(first & Self.limbMask, second &+ first &>> 51, third, fourth, fifth)
    }

    private init(carrying first: UInt64, _ second: UInt64, _ third: UInt64, _ fourth: UInt64, _ fifth: UInt64) {
        let mask = Self.limbMask
        let second = second &+ first >> 51
        let third = third &+ second >> 51
        let fourth = fourth &+ third >> 51
        let fifth = fifth &+ fourth >> 51
        limb0 = first & mask &+ (fifth >> 51) &* 19
        limb1 = second & mask
        limb2 = third & mask
        limb3 = fourth & mask
        limb4 = fifth & mask
    }

    var words: [UInt64] {
        let mask = Self.limbMask
        let wraps = [limb0, limb1, limb2, limb3, limb4].reduce(19) { ($0 &+ $1) >> 51 }
        let first = limb0 &+ wraps &* 19
        let second = limb1 &+ first >> 51
        let third = limb2 &+ second >> 51
        let fourth = limb3 &+ third >> 51
        let fifth = limb4 &+ fourth >> 51
        return [
            first & mask | second << 51,
            (second & mask) >> 13 | third << 38,
            (third & mask) >> 26 | fourth << 25,
            (fourth & mask) >> 39 | (fifth & mask) << 12,
        ]
    }

    var isOdd: Bool { words[0] & 1 == 1 }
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

    func squared(_ count: Int) -> Curve25519Field {
        var result = self
        for _ in 0..<count { result = result.squared }
        return result
    }

    var squared: Curve25519Field {
        let double0 = limb0 &* 2, double1 = limb1 &* 2, double2 = limb2 &* 2, wrapped3 = limb3 &* 19, wrapped4 = limb4 &* 19
        var first = WideSum(low: 0), second = first, third = first, fourth = first, fifth = first
        first.add(limb0, times: limb0); first.add(double1, times: wrapped4); first.add(double2, times: wrapped3)
        second.low = first.carry
        second.add(double0, times: limb1); second.add(double2, times: wrapped4); second.add(limb3, times: wrapped3)
        third.low = second.carry
        third.add(double0, times: limb2); third.add(limb1, times: limb1); third.add(limb3 &* 2, times: wrapped4)
        fourth.low = third.carry
        fourth.add(double0, times: limb3); fourth.add(double1, times: limb2); fourth.add(limb4, times: wrapped4)
        fifth.low = fourth.carry
        fifth.add(double0, times: limb4); fifth.add(double1, times: limb3); fifth.add(limb2, times: limb2)
        return Curve25519Field(folding: fifth.carry, first.limb, second.limb, third.limb, fourth.limb, fifth.limb)
    }

    func replaced(by other: Curve25519Field, where mask: UInt64) -> Curve25519Field {
        Curve25519Field(carrying: limb0 & ~mask | other.limb0 & mask, limb1 & ~mask | other.limb1 & mask,
                        limb2 & ~mask | other.limb2 & mask, limb3 & ~mask | other.limb3 & mask,
                        limb4 & ~mask | other.limb4 & mask)
    }

    static func == (left: Curve25519Field, right: Curve25519Field) -> Bool {
        left.words == right.words
    }

    static func + (left: Curve25519Field, right: Curve25519Field) -> Curve25519Field {
        Curve25519Field(carrying: left.limb0 &+ right.limb0, left.limb1 &+ right.limb1, left.limb2 &+ right.limb2,
                        left.limb3 &+ right.limb3, left.limb4 &+ right.limb4)
    }

    static func - (left: Curve25519Field, right: Curve25519Field) -> Curve25519Field {
        let double = limbMask * 2
        return Curve25519Field(carrying: left.limb0 &+ (double - 36) &- right.limb0, left.limb1 &+ double &- right.limb1,
                               left.limb2 &+ double &- right.limb2, left.limb3 &+ double &- right.limb3,
                               left.limb4 &+ double &- right.limb4)
    }

    func plus(_ other: Curve25519Field) -> Curve25519Field {
        Curve25519Field(limb0 &+ other.limb0, limb1 &+ other.limb1, limb2 &+ other.limb2, limb3 &+ other.limb3, limb4 &+ other.limb4)
    }

    func minus(_ other: Curve25519Field) -> Curve25519Field {
        let double = Self.limbMask * 2
        return Curve25519Field(limb0 &+ (double - 36) &- other.limb0, limb1 &+ double &- other.limb1, limb2 &+ double &- other.limb2,
                               limb3 &+ double &- other.limb3, limb4 &+ double &- other.limb4)
    }

    static func * (left: Curve25519Field, right: Curve25519Field) -> Curve25519Field {
        let wrapped1 = right.limb1 &* 19, wrapped2 = right.limb2 &* 19
        let wrapped3 = right.limb3 &* 19, wrapped4 = right.limb4 &* 19
        let first = left.column(right.limb0, wrapped4, wrapped3, wrapped2, wrapped1, carry: 0)
        let second = left.column(right.limb1, right.limb0, wrapped4, wrapped3, wrapped2, carry: first.carry)
        let third = left.column(right.limb2, right.limb1, right.limb0, wrapped4, wrapped3, carry: second.carry)
        let fourth = left.column(right.limb3, right.limb2, right.limb1, right.limb0, wrapped4, carry: third.carry)
        let fifth = left.column(right.limb4, right.limb3, right.limb2, right.limb1, right.limb0, carry: fourth.carry)
        return Curve25519Field(folding: fifth.carry, first.limb, second.limb, third.limb, fourth.limb, fifth.limb)
    }

    private func column(_ a: UInt64, _ b: UInt64, _ c: UInt64, _ d: UInt64, _ e: UInt64,
                        carry: UInt64) -> (limb: UInt64, carry: UInt64) {
        var sum = WideSum(low: carry)
        sum.add(limb0, times: a)
        sum.add(limb1, times: b)
        sum.add(limb2, times: c)
        sum.add(limb3, times: d)
        sum.add(limb4, times: e)
        return (sum.limb, sum.carry)
    }

    private struct WideSum {
        var high: UInt64 = 0
        var low: UInt64
        var limb: UInt64 { low & Curve25519Field.limbMask }
        var carry: UInt64 { high &<< 13 | low &>> 51 }

        mutating func add(_ left: UInt64, times right: UInt64) {
            let product = left.multipliedFullWidth(by: right)
            let (sum, overflow) = low.addingReportingOverflow(product.low)
            low = sum
            high = high &+ product.high &+ (overflow ? 1 : 0)
        }
    }
}
