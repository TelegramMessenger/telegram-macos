struct P256Field: Equatable {
    static let byteCount = 32
    static let zero = P256Field(0, 0, 0, 0)
    static let one = P256Field(1, 0xffff_ffff_0000_0000, 0xffff_ffff_ffff_ffff, 0xffff_fffe)

    private static let prime1: UInt64 = 0xffff_ffff
    private static let prime3: UInt64 = 0xffff_ffff_0000_0001
    private static let squaredRadix = P256Field(3, 0xffff_fffb_ffff_ffff, 0xffff_ffff_ffff_fffe, 0x4_ffff_fffd)

    private let limb0, limb1, limb2, limb3: UInt64

    private init(_ limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64) {
        (self.limb0, self.limb1, self.limb2, self.limb3) = (limb0, limb1, limb2, limb3)
    }

    private init(reducing limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64, carry: UInt64) {
        let (first, b0) = limb0.subtractingReportingOverflow(.max)
        var borrow: UInt64 = b0 ? 1 : 0
        let second = Self.subtract(Self.prime1, from: limb1, &borrow)
        let third = Self.subtract(0, from: limb2, &borrow)
        let fourth = Self.subtract(Self.prime3, from: limb3, &borrow)
        let keeps = 0 &- (borrow & ~carry)
        self.init(first ^ (first ^ limb0) & keeps, second ^ (second ^ limb1) & keeps,
                  third ^ (third ^ limb2) & keeps, fourth ^ (fourth ^ limb3) & keeps)
    }

    init?(bytes: [UInt8]) {
        guard bytes.count == Self.byteCount else { return nil }
        @inline(__always) func readBE(_ start: Int) -> UInt64 {
            UInt64(bytes[start]) << 56 | UInt64(bytes[start + 1]) << 48 | UInt64(bytes[start + 2]) << 40 | UInt64(bytes[start + 3]) << 32
                | UInt64(bytes[start + 4]) << 24 | UInt64(bytes[start + 5]) << 16 | UInt64(bytes[start + 6]) << 8 | UInt64(bytes[start + 7])
        }
        let l0 = readBE(24), l1 = readBE(16), l2 = readBE(8), l3 = readBE(0)
        let (_, b0) = l0.subtractingReportingOverflow(.max)
        var borrow: UInt64 = b0 ? 1 : 0
        _ = Self.subtract(Self.prime1, from: l1, &borrow)
        _ = Self.subtract(0, from: l2, &borrow)
        _ = Self.subtract(Self.prime3, from: l3, &borrow)
        guard borrow == 1 else { return nil }
        self = P256Field(l0, l1, l2, l3) * Self.squaredRadix
    }

    var bytes: [UInt8] {
        let plain = self * P256Field(1, 0, 0, 0)
        var out = [UInt8](repeating: 0, count: 32)
        @inline(__always) func writeBE(_ limb: UInt64, _ start: Int) {
            out[start] = UInt8(truncatingIfNeeded: limb >> 56)
            out[start + 1] = UInt8(truncatingIfNeeded: limb >> 48)
            out[start + 2] = UInt8(truncatingIfNeeded: limb >> 40)
            out[start + 3] = UInt8(truncatingIfNeeded: limb >> 32)
            out[start + 4] = UInt8(truncatingIfNeeded: limb >> 24)
            out[start + 5] = UInt8(truncatingIfNeeded: limb >> 16)
            out[start + 6] = UInt8(truncatingIfNeeded: limb >> 8)
            out[start + 7] = UInt8(truncatingIfNeeded: limb)
        }
        writeBE(plain.limb3, 0)
        writeBE(plain.limb2, 8)
        writeBE(plain.limb1, 16)
        writeBE(plain.limb0, 24)
        return out
    }

    var isZeroMask: UInt64 {
        let any = limb0 | limb1 | limb2 | limb3
        return 0 &- (((any | (0 &- any)) &>> 63) ^ 1)
    }

    var inverse: P256Field {
        let ones2 = squared * self, ones3 = ones2.squared * self, ones6 = ones3.squared(3) * ones3
        let ones12 = ones6.squared(6) * ones6, ones15 = ones12.squared(3) * ones3
        let ones30 = ones15.squared(15) * ones15, ones32 = ones30.squared(2) * ones2
        let high = (ones32.squared(32) * self).squared(128) * ones32
        return ((high.squared(32) * ones32).squared(30) * ones30).squared(2) * self
    }

    func squared(_ count: Int) -> P256Field {
        var result = self
        for _ in 0 ..< count { result = result.squared }
        return result
    }

    @inline(__always)
    func masked(_ mask: UInt64) -> P256Field {
        P256Field(limb0 & mask, limb1 & mask, limb2 & mask, limb3 & mask)
    }

    @inline(__always)
    func selecting(_ other: P256Field, when mask: UInt64) -> P256Field {
        P256Field(limb0 ^ ((limb0 ^ other.limb0) & mask), limb1 ^ ((limb1 ^ other.limb1) & mask),
                  limb2 ^ ((limb2 ^ other.limb2) & mask), limb3 ^ ((limb3 ^ other.limb3) & mask))
    }

    @inline(__always)
    static func | (left: P256Field, right: P256Field) -> P256Field {
        P256Field(left.limb0 | right.limb0, left.limb1 | right.limb1, left.limb2 | right.limb2, left.limb3 | right.limb3)
    }

    var doubled: P256Field {
        P256Field(reducing: limb0 &<< 1, (limb1 &<< 1) | (limb0 &>> 63),
                  (limb2 &<< 1) | (limb1 &>> 63), (limb3 &<< 1) | (limb2 &>> 63), carry: limb3 &>> 63)
    }

    var negated: P256Field {
        let (l0, b0) = UInt64.max.subtractingReportingOverflow(limb0)
        var borrow: UInt64 = b0 ? 1 : 0
        let l1 = Self.subtract(limb1, from: Self.prime1, &borrow)
        let l2 = Self.subtract(limb2, from: 0, &borrow)
        let l3 = Self.subtract(limb3, from: Self.prime3, &borrow)
        let nonZero = ~isZeroMask
        return P256Field(l0 & nonZero, l1 & nonZero, l2 & nonZero, l3 & nonZero)
    }

    static func + (left: P256Field, right: P256Field) -> P256Field {
        let (first, c0) = left.limb0.addingReportingOverflow(right.limb0)
        var carry: UInt64 = c0 ? 1 : 0
        let second = add(left.limb1, right.limb1, &carry)
        let third = add(left.limb2, right.limb2, &carry)
        let fourth = add(left.limb3, right.limb3, &carry)
        return P256Field(reducing: first, second, third, fourth, carry: carry)
    }

    static func - (left: P256Field, right: P256Field) -> P256Field {
        let (first, b0) = left.limb0.subtractingReportingOverflow(right.limb0)
        var borrow: UInt64 = b0 ? 1 : 0
        let second = subtract(right.limb1, from: left.limb1, &borrow)
        let third = subtract(right.limb2, from: left.limb2, &borrow)
        let fourth = subtract(right.limb3, from: left.limb3, &borrow)
        let mask = 0 &- borrow
        let (r0, c0) = first.addingReportingOverflow(mask)
        var carry: UInt64 = c0 ? 1 : 0
        return P256Field(r0, add(second, prime1 & mask, &carry),
                         add(third, 0, &carry), add(fourth, prime3 & mask, &carry))
    }

    static func * (left: P256Field, right: P256Field) -> P256Field {
        var sum = Product()
        sum.addRow(left, times: right.limb0)
        sum.addRow(left, times: right.limb1)
        sum.addRow(left, times: right.limb2)
        sum.addRow(left, times: right.limb3)
        return P256Field(reducing: sum.limb0, sum.limb1, sum.limb2, sum.limb3, carry: sum.limb4)
    }

    var squared: P256Field {
        let m01 = limb0.multipliedFullWidth(by: limb1)
        let cross1 = m01.low
        var carry = m01.high
        let cross2 = Self.multiplyNoTerm(limb0, limb2, &carry)
        var cross3 = Self.multiplyNoTerm(limb0, limb3, &carry), cross4 = carry
        let m12 = limb1.multipliedFullWidth(by: limb2)
        let (c3, o3) = m12.low.addingReportingOverflow(cross3)
        cross3 = c3
        carry = m12.high &+ (o3 ? 1 : 0)
        cross4 = Self.multiply(limb1, limb3, adding: cross4, &carry)
        let cross5 = Self.multiplyNoTerm(limb2, limb3, &carry), cross6 = carry
        let square0 = limb0.multipliedFullWidth(by: limb0), square1 = limb1.multipliedFullWidth(by: limb1)
        let square2 = limb2.multipliedFullWidth(by: limb2), square3 = limb3.multipliedFullWidth(by: limb3)
        let (word1, c1) = (cross1 &<< 1).addingReportingOverflow(square0.high)
        carry = c1 ? 1 : 0
        let word2 = Self.add(cross2 &<< 1 | cross1 &>> 63, square1.low, &carry)
        let word3 = Self.add(cross3 &<< 1 | cross2 &>> 63, square1.high, &carry)
        let word4 = Self.add(cross4 &<< 1 | cross3 &>> 63, square2.low, &carry)
        let word5 = Self.add(cross5 &<< 1 | cross4 &>> 63, square2.high, &carry)
        let word6 = Self.add(cross6 &<< 1 | cross5 &>> 63, square3.low, &carry)
        let word7 = Self.add(cross6 &>> 63, square3.high, &carry)
        var low = Product(limb0: square0.low, limb1: word1, limb2: word2, limb3: word3)
        low.fold()
        low.fold()
        low.fold()
        low.fold()
        let (first, fc) = low.limb0.addingReportingOverflow(word4)
        carry = fc ? 1 : 0
        let second = Self.add(low.limb1, word5, &carry)
        let third = Self.add(low.limb2, word6, &carry)
        let fourth = Self.add(low.limb3, word7, &carry)
        return P256Field(reducing: first, second, third, fourth, carry: carry)
    }

    private struct Product {
        var limb0: UInt64 = 0, limb1: UInt64 = 0, limb2: UInt64 = 0, limb3: UInt64 = 0, limb4: UInt64 = 0

        @inline(__always)
        mutating func addRow(_ left: P256Field, times factor: UInt64) {
            let m0 = left.limb0.multipliedFullWidth(by: factor)
            let (s0, o0) = m0.low.addingReportingOverflow(limb0)
            limb0 = s0
            var carry = m0.high &+ (o0 ? 1 : 0)
            limb1 = P256Field.multiply(left.limb1, factor, adding: limb1, &carry)
            limb2 = P256Field.multiply(left.limb2, factor, adding: limb2, &carry)
            limb3 = P256Field.multiply(left.limb3, factor, adding: limb3, &carry)
            let (s4, o4) = limb4.addingReportingOverflow(carry)
            limb4 = s4
            fold(carry: o4 ? 1 : 0)
        }

        @inline(__always)
        mutating func fold(carry top: UInt64 = 0) {
            let low = limb0
            let tail = low.multipliedFullWidth(by: P256Field.prime3)
            let (r0, c0) = limb1.addingReportingOverflow(low &<< 32)
            limb0 = r0
            var carry: UInt64 = c0 ? 1 : 0
            limb1 = P256Field.add(limb2, low &>> 32, &carry)
            limb2 = P256Field.add(limb3, tail.low, &carry)
            limb3 = P256Field.add(limb4, tail.high, &carry)
            limb4 = top &+ carry
        }
    }

    @inline(__always)
    private static func multiplyNoTerm(_ left: UInt64, _ right: UInt64, _ carry: inout UInt64) -> UInt64 {
        let product = left.multipliedFullWidth(by: right)
        let (s1, o1) = product.low.addingReportingOverflow(carry)
        carry = product.high &+ (o1 ? 1 : 0)
        return s1
    }

    @inline(__always)
    private static func multiply(_ left: UInt64, _ right: UInt64, adding term: UInt64, _ carry: inout UInt64) -> UInt64 {
        let product = left.multipliedFullWidth(by: right)
        let (s1, o1) = product.low.addingReportingOverflow(term)
        let (s2, o2) = s1.addingReportingOverflow(carry)
        carry = product.high &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        return s2
    }

    @inline(__always)
    private static func add(_ left: UInt64, _ right: UInt64, _ carry: inout UInt64) -> UInt64 {
        let (s1, o1) = left.addingReportingOverflow(right)
        let (s2, o2) = s1.addingReportingOverflow(carry)
        carry = (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        return s2
    }

    @inline(__always)
    private static func subtract(_ right: UInt64, from left: UInt64, _ borrow: inout UInt64) -> UInt64 {
        let (d1, o1) = left.subtractingReportingOverflow(right)
        let (d2, o2) = d1.subtractingReportingOverflow(borrow)
        borrow = (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        return d2
    }
}

private struct P256Affine {
    static let zero = P256Affine(x: .zero, y: .zero)
    let x, y: P256Field
}

struct P256Point {
    static let identity = P256Point(x: .zero, y: .one, z: .zero)
    static let base = P256Point(x: [
        0x6b, 0x17, 0xd1, 0xf2, 0xe1, 0x2c, 0x42, 0x47, 0xf8, 0xbc, 0xe6, 0xe5, 0x63, 0xa4, 0x40, 0xf2, 0x77, 0x03, 0x7d, 0x81, 0x2d, 0xeb, 0x33, 0xa0, 0xf4, 0xa1, 0x39, 0x45, 0xd8, 0x98, 0xc2, 0x96,
    ], y: [
        0x4f, 0xe3, 0x42, 0xe2, 0xfe, 0x1a, 0x7f, 0x9b, 0x8e, 0xe7, 0xeb, 0x4a, 0x7c, 0x0f, 0x9e, 0x16, 0x2b, 0xce, 0x33, 0x57, 0x6b, 0x31, 0x5e, 0xce, 0xcb, 0xb6, 0x40, 0x68, 0x37, 0xbf, 0x51, 0xf5,
    ])!

    private static let coefficient = P256Field(bytes: [
        0x5a, 0xc6, 0x35, 0xd8, 0xaa, 0x3a, 0x93, 0xe7, 0xb3, 0xeb, 0xbd, 0x55, 0x76, 0x98, 0x86, 0xbc, 0x65, 0x1d, 0x06, 0xb0, 0xcc, 0x53, 0xb0, 0xf6, 0x3b, 0xce, 0x3c, 0x3e, 0x27, 0xd2, 0x60, 0x4b,
    ])!

    private static let baseTables: [[P256Affine]] = {
        var jacobians: [P256Point] = []
        jacobians.reserveCapacity(16)
        var step = P256Point.base
        for _ in 0 ..< 16 {
            jacobians.append(step)
            for _ in 0 ..< 16 { step = step.doubled }
        }
        let bases = batchToAffine(jacobians)
        var allJac: [P256Point] = []
        allJac.reserveCapacity(16 * 15)
        for chunk in 0 ..< 16 {
            let b = bases[chunk]
            let start = chunk * 15
            allJac.append(P256Point(x: b.x, y: b.y, z: .one))
            for index in 1 ..< 15 {
                if index & 1 == 1 {
                    allJac.append(allJac[start + (index >> 1)].doubled)
                } else {
                    allJac.append(allJac[start + index - 1].addingDisjoint(b, isIdentity: 0))
                }
            }
        }
        let allAffine = batchToAffine(allJac)
        return (0 ..< 16).map { chunk in Array(allAffine[chunk * 15 ..< chunk * 15 + 15]) }
    }()

    private let x, y, z: P256Field

    private init(x: P256Field, y: P256Field, z: P256Field) {
        (self.x, self.y, self.z) = (x, y, z)
    }

    init?(x: [UInt8], y: [UInt8]) {
        guard let x = P256Field(bytes: x), let y = P256Field(bytes: y) else { return nil }
        let threeX = x.doubled + x
        guard y.squared == x.squared * x - threeX + Self.coefficient else { return nil }
        self.init(x: x, y: y, z: .one)
    }

    var coordinates: (x: [UInt8], y: [UInt8])? {
        guard z != .zero else { return nil }
        let zInv = z.inverse
        let zInv2 = zInv.squared
        return ((x * zInv2).bytes, (y * zInv2 * zInv).bytes)
    }

    @inline(__always)
    private func selecting(_ other: P256Point, when mask: UInt64) -> P256Point {
        P256Point(x: x.selecting(other.x, when: mask), y: y.selecting(other.y, when: mask), z: z.selecting(other.z, when: mask))
    }

    var doubled: P256Point {
        let delta = z.squared
        let gamma = y.squared
        let beta = x * gamma
        let alpha = (x - delta) * (x + delta)
        let alpha3 = alpha.doubled + alpha
        let beta4 = beta.doubled.doubled
        let x3 = alpha3.squared - beta4.doubled
        let z3 = (y + z).squared - gamma - delta
        let y3 = alpha3 * (beta4 - x3) - gamma.doubled.squared.doubled
        return P256Point(x: x3, y: y3, z: z3)
    }

    private func addingDisjoint(_ q: P256Affine, isIdentity qZero: UInt64) -> P256Point {
        let z1z1 = z.squared
        let u2 = q.x * z1z1
        let s2 = q.y * z * z1z1
        let h = u2 - x
        let hh = h.squared
        let i4 = hh.doubled.doubled
        let j = h * i4
        let r = (s2 - y).doubled
        let v = x * i4
        let x3 = r.squared - j - v.doubled
        let y3 = r * (v - x3) - (y * j).doubled
        let z3 = (z + h).squared - z1z1 - hh
        let sum = P256Point(x: x3, y: y3, z: z3)
        let pZero = z.isZeroMask
        let fromQ = sum.selecting(P256Point(x: q.x, y: q.y, z: .one), when: pZero)
        return fromQ.selecting(self, when: qZero)
    }

    private static func batchToAffine(_ points: [P256Point]) -> [P256Affine] {
        let count = points.count
        var products = [P256Field](repeating: .one, count: count)
        products[0] = points[0].z
        for index in 1 ..< count {
            products[index] = products[index - 1] * points[index].z
        }
        var inverse = products[count - 1].inverse
        var affine = [P256Affine](repeating: .zero, count: count)
        for index in stride(from: count - 1, through: 1, by: -1) {
            let zInv = inverse * products[index - 1]
            inverse = inverse * points[index].z
            let zInv2 = zInv.squared
            affine[index] = P256Affine(x: points[index].x * zInv2, y: points[index].y * zInv2 * zInv)
        }
        let zInv0 = inverse
        let zInv02 = zInv0.squared
        affine[0] = P256Affine(x: points[0].x * zInv02, y: points[0].y * zInv02 * zInv0)
        return affine
    }

    private static func affineMultiples(of base: P256Affine, count: Int) -> [P256Affine] {
        var jac: [P256Point] = []
        jac.reserveCapacity(count)
        jac.append(P256Point(x: base.x, y: base.y, z: .one))
        for index in 1 ..< count {
            if index & 1 == 1 {
                jac.append(jac[index >> 1].doubled)
            } else {
                jac.append(jac[index - 1].addingDisjoint(base, isIdentity: 0))
            }
        }
        return batchToAffine(jac)
    }

    static func multipliedBase(bySecret scalar: [UInt8]) -> P256Point {
        let tables = Self.baseTables
        var sum = Self.identity
        for step in 0 ..< 4 {
            if step > 0 {
                sum = sum.doubled.doubled.doubled.doubled
            }
            let byteOffset = step >> 1
            let highNibble = step & 1 == 0
            for chunk in 0 ..< 16 {
                let byte = scalar[(15 - chunk) * 2 + byteOffset]
                let digit = highNibble ? (byte >> 4) : (byte & 15)
                let (point, isZero) = entry(UInt64(digit), of: tables[chunk])
                sum = sum.addingDisjoint(point, isIdentity: isZero)
            }
        }
        return sum
    }

    func multiplied(bySecret scalar: [UInt8]) -> P256Point {
        let multiples = Self.affineMultiples(of: P256Affine(x: x, y: y), count: 16)
        @inline(__always) func readBE(_ start: Int) -> UInt64 {
            UInt64(scalar[start]) << 56 | UInt64(scalar[start + 1]) << 48 | UInt64(scalar[start + 2]) << 40 | UInt64(scalar[start + 3]) << 32
                | UInt64(scalar[start + 4]) << 24 | UInt64(scalar[start + 5]) << 16 | UInt64(scalar[start + 6]) << 8 | UInt64(scalar[start + 7])
        }
        let w0 = readBE(24), w1 = readBE(16), w2 = readBE(8), w3 = readBE(0)
        @inline(__always) func window(_ bitPos: Int) -> UInt64 {
            if bitPos < 0 { return (w0 &<< 1) & 63 }
            let wordIndex = bitPos >> 6
            let bitOffset = bitPos & 63
            let low: UInt64
            let high: UInt64
            switch wordIndex {
            case 0: low = w0; high = w1
            case 1: low = w1; high = w2
            case 2: low = w2; high = w3
            default: low = w3; high = 0
            }
            let raw = bitOffset == 0 ? low : (low &>> bitOffset) | (high &<< (64 - bitOffset))
            return raw & 63
        }
        let topDigit = ((w3 &>> 62) &+ 1) &>> 1
        let (topPoint, topZero) = Self.entry(topDigit, of: multiples)
        var sum = P256Point(x: topPoint.x, y: topPoint.y, z: .one).selecting(Self.identity, when: topZero)
        for index in stride(from: 50, through: 0, by: -1) {
            sum = sum.doubled.doubled.doubled.doubled.doubled
            let raw = window(index * 5 - 1)
            let signMask = 0 &- (raw &>> 5)
            let absDigit = ((raw ^ (signMask & 63)) &+ 1) &>> 1
            let (basePoint, isZero) = Self.entry(absDigit, of: multiples)
            let signedPoint = P256Affine(x: basePoint.x, y: basePoint.y.selecting(basePoint.y.negated, when: signMask))
            sum = sum.addingDisjoint(signedPoint, isIdentity: isZero)
        }
        return sum
    }

    private static func entry(_ digit: UInt64, of points: [P256Affine]) -> (point: P256Affine, isZero: UInt64) {
        var rx = P256Field.zero, ry = P256Field.zero
        for index in 0 ..< points.count {
            let diff = UInt64(index + 1) ^ digit
            let mask = 0 &- (((diff | (0 &- diff)) &>> 63) ^ 1)
            let point = points[index]
            rx = rx | point.x.masked(mask)
            ry = ry | point.y.masked(mask)
        }
        let isZero = 0 &- (((digit | (0 &- digit)) &>> 63) ^ 1)
        return (P256Affine(x: rx, y: ry), isZero)
    }
}
