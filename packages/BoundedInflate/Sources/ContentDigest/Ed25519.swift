import Foundation

extension SHA512Digest.Hasher {
    mutating func update(_ data: Data) {
        let chunkBytes = 1 << 16
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: chunkBytes, limitedBy: data.endIndex) ?? data.endIndex
            update([UInt8](data[start ..< end]))
            start = end
        }
    }
}

public enum Ed25519 {
    public static let publicKeyBytes = 32
    private static let signatureBytes = 64

    private static let order0: UInt64 = 0x5812631a5cf5d3ed
    private static let order1: UInt64 = 0x14def9dea2f79cd6
    private static let order2: UInt64 = 0
    private static let order3: UInt64 = 1 << 60

    private static let barrett0: UInt64 = 0xed9ce5a30a2c131b
    private static let barrett1: UInt64 = 0x2106215d086329a7
    private static let barrett2: UInt64 = 0xffffffffffffffeb
    private static let barrett3: UInt64 = .max
    private static let barrett4: UInt64 = 0xf

    public static func isValidSignature(_ signature: Data, for message: Data, publicKey: Data) -> Bool {
        guard signature.count == signatureBytes, publicKey.count == publicKeyBytes else { return false }
        let sigBytes = [UInt8](signature), keyBytes = [UInt8](publicKey)
        let c0 = word(sigBytes, 0), c1 = word(sigBytes, 8), c2 = word(sigBytes, 16), c3 = word(sigBytes, 24)
        let r0 = word(sigBytes, 32), r1 = word(sigBytes, 40), r2 = word(sigBytes, 48), r3 = word(sigBytes, 56)
        guard precedesOrder(r0, r1, r2, r3) else { return false }
        let k0 = word(keyBytes, 0), k1 = word(keyBytes, 8), k2 = word(keyBytes, 16), k3 = word(keyBytes, 24)
        guard let key = EdwardsPoint(w0: k0, w1: k1, w2: k2, w3: k3) else { return false }
        var hasher = SHA512Digest.Hasher()
        hasher.update(sigBytes[..<32])
        hasher.update(keyBytes)
        hasher.update(message)
        let digest = hasher.finalize()
        let challenge = reducedTuple(
            word(digest, 0), word(digest, 8), word(digest, 16), word(digest, 24),
            word(digest, 32), word(digest, 40), word(digest, 48), word(digest, 56)
        )
        let point = EdwardsPoint.baseMultiplied(by: (r0, r1, r2, r3), adding: key.negated, multipliedBy: challenge)
        return point.matchesEncoded(w0: c0, w1: c1, w2: c2, w3: c3)
    }

    @inline(__always)
    static func word(_ bytes: [UInt8], _ start: Int) -> UInt64 {
        let low = UInt64(bytes[start])
            | UInt64(bytes[start + 1]) &<< 8
            | UInt64(bytes[start + 2]) &<< 16
            | UInt64(bytes[start + 3]) &<< 24
        let high = UInt64(bytes[start + 4])
            | UInt64(bytes[start + 5]) &<< 8
            | UInt64(bytes[start + 6]) &<< 16
            | UInt64(bytes[start + 7]) &<< 24
        return low | high &<< 32
    }

    static func littleEndianWords(_ bytes: ArraySlice<UInt8>) -> [UInt64] {
        var result: [UInt64] = []
        result.reserveCapacity(bytes.count / 8)
        var start = bytes.startIndex
        while start < bytes.endIndex {
            let low = UInt64(bytes[start])
                | UInt64(bytes[start + 1]) &<< 8
                | UInt64(bytes[start + 2]) &<< 16
                | UInt64(bytes[start + 3]) &<< 24
            let high = UInt64(bytes[start + 4])
                | UInt64(bytes[start + 5]) &<< 8
                | UInt64(bytes[start + 6]) &<< 16
                | UInt64(bytes[start + 7]) &<< 24
            result.append(low | high &<< 32)
            start += 8
        }
        return result
    }

    @inline(__always)
    private static func precedesOrder(_ w0: UInt64, _ w1: UInt64, _ w2: UInt64, _ w3: UInt64) -> Bool {
        if w3 != order3 { return w3 < order3 }
        if w2 != order2 { return w2 < order2 }
        if w1 != order1 { return w1 < order1 }
        return w0 < order0
    }

    static func reduced(_ wide: [UInt64]) -> [UInt64] {
        let r = reducedTuple(wide[0], wide[1], wide[2], wide[3], wide[4], wide[5], wide[6], wide[7])
        return [r.0, r.1, r.2, r.3]
    }

    static func reducedTuple(_ w0: UInt64, _ w1: UInt64, _ w2: UInt64, _ w3: UInt64,
                             _ w4: UInt64, _ w5: UInt64, _ w6: UInt64, _ w7: UInt64) -> (UInt64, UInt64, UInt64, UInt64) {
        var q = (UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0),
                 UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
        @inline(__always)
        func addRow5(_ a: UInt64, shift: Int) {
            var carry: UInt64 = 0
            @inline(__always)
            func mac(_ dst: inout UInt64, _ b: UInt64) {
                let p = a.multipliedFullWidth(by: b)
                let (s1, o1) = dst.addingReportingOverflow(p.low)
                let (s2, o2) = s1.addingReportingOverflow(carry)
                dst = s2
                carry = p.high &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            switch shift {
            case 0:
                mac(&q.0, barrett0); mac(&q.1, barrett1); mac(&q.2, barrett2); mac(&q.3, barrett3); mac(&q.4, barrett4); q.5 = carry
            case 1:
                mac(&q.1, barrett0); mac(&q.2, barrett1); mac(&q.3, barrett2); mac(&q.4, barrett3); mac(&q.5, barrett4); q.6 = carry
            case 2:
                mac(&q.2, barrett0); mac(&q.3, barrett1); mac(&q.4, barrett2); mac(&q.5, barrett3); mac(&q.6, barrett4); q.7 = carry
            case 3:
                mac(&q.3, barrett0); mac(&q.4, barrett1); mac(&q.5, barrett2); mac(&q.6, barrett3); mac(&q.7, barrett4); q.8 = carry
            default:
                mac(&q.4, barrett0); mac(&q.5, barrett1); mac(&q.6, barrett2); mac(&q.7, barrett3); mac(&q.8, barrett4); q.9 = carry
            }
        }
        addRow5(w3, shift: 0)
        addRow5(w4, shift: 1)
        addRow5(w5, shift: 2)
        addRow5(w6, shift: 3)
        addRow5(w7, shift: 4)

        var p0: UInt64 = 0, p1: UInt64 = 0, p2: UInt64 = 0, p3: UInt64 = 0, p4: UInt64 = 0
        @inline(__always)
        func mulOrderRow(_ a: UInt64, shift: Int) {
            var carry: UInt64 = 0
            @inline(__always)
            func mac(_ dst: inout UInt64, _ b: UInt64) {
                let p = a.multipliedFullWidth(by: b)
                let (s1, o1) = dst.addingReportingOverflow(p.low)
                let (s2, o2) = s1.addingReportingOverflow(carry)
                dst = s2
                carry = p.high &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            switch shift {
            case 0:
                mac(&p0, order0); mac(&p1, order1); mac(&p2, order2); mac(&p3, order3); p4 &+= carry
            case 1:
                mac(&p1, order0); mac(&p2, order1); mac(&p3, order2); mac(&p4, order3)
            case 2:
                mac(&p2, order0); mac(&p3, order1); mac(&p4, order2)
            case 3:
                mac(&p3, order0); mac(&p4, order1)
            default:
                p4 &+= a &* order0
            }
        }
        mulOrderRow(q.5, shift: 0)
        mulOrderRow(q.6, shift: 1)
        mulOrderRow(q.7, shift: 2)
        mulOrderRow(q.8, shift: 3)
        mulOrderRow(q.9, shift: 4)

        var r0 = w0, r1 = w1, r2 = w2, r3 = w3, r4 = w4
        _ = subtract5(&r0, &r1, &r2, &r3, &r4, p0, p1, p2, p3, p4)
        for _ in 0 ..< 2 {
            var d0 = r0, d1 = r1, d2 = r2, d3 = r3, d4 = r4
            let keeps = 0 &- subtract5(&d0, &d1, &d2, &d3, &d4, order0, order1, order2, order3, 0)
            r0 = r0 & keeps | d0 & ~keeps
            r1 = r1 & keeps | d1 & ~keeps
            r2 = r2 & keeps | d2 & ~keeps
            r3 = r3 & keeps | d3 & ~keeps
            r4 = r4 & keeps | d4 & ~keeps
        }
        return (r0, r1, r2, r3)
    }

    @inline(__always)
    private static func subtract5(_ r0: inout UInt64, _ r1: inout UInt64, _ r2: inout UInt64, _ r3: inout UInt64, _ r4: inout UInt64,
                                  _ b0: UInt64, _ b1: UInt64, _ b2: UInt64, _ b3: UInt64, _ b4: UInt64) -> UInt64 {
        var borrow: UInt64 = 0
        @inline(__always)
        func sub(_ a: inout UInt64, _ b: UInt64) {
            let (p, o1) = a.subtractingReportingOverflow(b)
            let (w, o2) = p.subtractingReportingOverflow(borrow)
            a = w
            borrow = (o1 ? 1 : 0) | (o2 ? 1 : 0)
        }
        sub(&r0, b0); sub(&r1, b1); sub(&r2, b2); sub(&r3, b3); sub(&r4, b4)
        return borrow
    }

    static func productTuple(_ left: (UInt64, UInt64, UInt64, UInt64), _ right: (UInt64, UInt64, UInt64, UInt64),
                             adding term: (UInt64, UInt64, UInt64, UInt64)) -> (UInt64, UInt64, UInt64, UInt64) {
        var r0 = term.0, r1 = term.1, r2 = term.2, r3 = term.3, r4: UInt64 = 0, r5: UInt64 = 0, r6: UInt64 = 0, r7: UInt64 = 0
        @inline(__always)
        func addRow4(_ a: UInt64, _ s0: inout UInt64, _ s1: inout UInt64, _ s2: inout UInt64, _ s3: inout UInt64, _ s4: inout UInt64) {
            var carry: UInt64 = 0
            @inline(__always)
            func mac(_ dst: inout UInt64, _ b: UInt64) {
                let p = a.multipliedFullWidth(by: b)
                let (p1, o1) = dst.addingReportingOverflow(p.low)
                let (p2, o2) = p1.addingReportingOverflow(carry)
                dst = p2
                carry = p.high &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            mac(&s0, right.0); mac(&s1, right.1); mac(&s2, right.2); mac(&s3, right.3)
            s4 &+= carry
        }
        addRow4(left.0, &r0, &r1, &r2, &r3, &r4)
        addRow4(left.1, &r1, &r2, &r3, &r4, &r5)
        addRow4(left.2, &r2, &r3, &r4, &r5, &r6)
        addRow4(left.3, &r3, &r4, &r5, &r6, &r7)
        return reducedTuple(r0, r1, r2, r3, r4, r5, r6, r7)
    }

    static func product(_ left: [UInt64], _ right: [UInt64], adding term: [UInt64]) -> [UInt64] {
        let r = productTuple((left[0], left[1], left[2], left[3]), (right[0], right[1], right[2], right[3]), adding: (term[0], term[1], term[2], term[3]))
        return [r.0, r.1, r.2, r.3]
    }
}

struct EdwardsPoint {
    struct Addend {
        fileprivate var sum, difference, doubleZ, scaledT: Curve25519Field

        fileprivate init(_ point: EdwardsPoint) {
            (sum, difference) = (point.y + point.x, point.y - point.x)
            (doubleZ, scaledT) = (point.z + point.z, point.t * doubleCoefficient)
        }
    }

    struct Precomputed {
        static let identity = Precomputed(yPlusX: .one, yMinusX: .one, xy2d: .zero)

        fileprivate var yPlusX, yMinusX, xy2d: Curve25519Field

        @inline(__always)
        fileprivate mutating func replace(by other: Precomputed, where mask: UInt64) {
            yPlusX = yPlusX.replaced(by: other.yPlusX, where: mask)
            yMinusX = yMinusX.replaced(by: other.yMinusX, where: mask)
            xy2d = xy2d.replaced(by: other.xy2d, where: mask)
        }
    }

    static let identity = EdwardsPoint(x: .zero, y: .one, z: .one, t: .zero)
    static let base = EdwardsPoint(w0: 0x6666666666666658, w1: 0x6666666666666666, w2: 0x6666666666666666, w3: 0x6666666666666666)!

    private static let coefficient = (.zero - Curve25519Field(121665)) * Curve25519Field(121666).inverse
    private static let doubleCoefficient = coefficient + coefficient
    private static let squareRootOfMinusOne = Curve25519Field(2).fourthRoot.squared * Curve25519Field(2)

    private struct StaticTables {
        let oddBaseMultiples: ContiguousArray<Precomputed>
        let baseComb: ContiguousArray<Precomputed>
        let topCarry: Precomputed
    }

    private static let tables: StaticTables = {
        var rawPoints: [EdwardsPoint] = []
        rawPoints.reserveCapacity(64 + 32 * 8 + 1)

        let doubleBase = Addend(base.doubled())
        var oddCurrent = base
        for index in 0 ..< 64 {
            rawPoints.append(oddCurrent)
            if index + 1 < 64 { oddCurrent = oddCurrent.adding(doubleBase) }
        }

        var groupBase = base
        for group in 0 ..< 32 {
            let step = Addend(groupBase)
            var current = groupBase
            for multiple in 0 ..< 8 {
                rawPoints.append(current)
                if multiple + 1 < 8 { current = current.adding(step) }
            }
            if group < 31 {
                groupBase = current.doubled(keepsT: false).doubled(keepsT: false).doubled(keepsT: false).doubled(keepsT: false).doubled()
            } else {
                let carry256 = current.doubled(keepsT: false).doubled(keepsT: false).doubled(keepsT: false).doubled(keepsT: false).doubled()
                rawPoints.append(carry256)
            }
        }

        let zInverses = Curve25519Field.batchInverse(rawPoints.map(\.z))
        var precomputed = ContiguousArray<Precomputed>()
        precomputed.reserveCapacity(rawPoints.count)
        for index in 0 ..< rawPoints.count {
            let inv = zInverses[index]
            let x = rawPoints[index].x * inv
            let y = rawPoints[index].y * inv
            precomputed.append(Precomputed(yPlusX: y + x, yMinusX: y - x, xy2d: (x * y) * doubleCoefficient))
        }
        return StaticTables(
            oddBaseMultiples: ContiguousArray(precomputed[0 ..< 64]),
            baseComb: ContiguousArray(precomputed[64 ..< 64 + 32 * 8]),
            topCarry: precomputed[64 + 32 * 8]
        )
    }()

    private let x, y, z, t: Curve25519Field

    @inline(__always)
    private init(x: Curve25519Field, y: Curve25519Field, z: Curve25519Field, t: Curve25519Field) {
        self.x = x
        self.y = y
        self.z = z
        self.t = t
    }

    init?(words: [UInt64]) {
        self.init(w0: words[0], w1: words[1], w2: words[2], w3: words[3])
    }

    init?(w0: UInt64, w1: UInt64, w2: UInt64, w3: UInt64) {
        let masked3 = w3 & (.max >> 1)
        guard !(masked3 == (.max >> 1) && w2 == .max && w1 == .max && w0 >= .max - 18) else { return nil }
        let y = Curve25519Field(w0: w0, w1: w1, w2: w2, w3: w3)
        let square = y.squared, top = square - .one, bottom = Self.coefficient * square + .one
        let cube = bottom.squared * bottom
        var x = top * cube * (top * cube.squared * bottom).fourthRoot
        let check = bottom * x.squared
        if check != top {
            guard check == .zero - top else { return nil }
            x = x * Self.squareRootOfMinusOne
        }
        let isNegative = w3 >> 63 == 1
        if x.isOdd != isNegative { x = .zero - x }
        guard x.isOdd == isNegative else { return nil }
        self.init(x: x, y: y, z: .one, t: x * y)
    }

    var words: [UInt64] {
        let inverse = z.inverse
        var words = (y * inverse).words
        words[3] |= (x * inverse).isOdd ? 1 << 63 : 0
        return words
    }

    var wordTuple: (UInt64, UInt64, UInt64, UInt64) {
        let inverse = z.inverse
        let (w0, w1, w2, w3) = (y * inverse).wordTuple
        return (w0, w1, w2, w3 | ((x * inverse).isOdd ? 1 << 63 : 0))
    }

    func matchesEncoded(w0: UInt64, w1: UInt64, w2: UInt64, w3: UInt64) -> Bool {
        let masked3 = w3 & (.max >> 1)
        guard !(masked3 == (.max >> 1) && w2 == .max && w1 == .max && w0 >= .max - 18) else { return false }
        let expectedY = Curve25519Field(w0: w0, w1: w1, w2: w2, w3: masked3)
        guard y == expectedY * z else { return false }
        let isNegative = w3 >> 63 == 1
        return (x * z.inverse).isOdd == isNegative
    }

    var negated: EdwardsPoint {
        EdwardsPoint(x: .zero - x, y: y, z: z, t: .zero - t)
    }

    @inline(__always)
    private func adding(_ other: Addend, isNegative: Bool = false, keepsT: Bool = true) -> EdwardsPoint {
        let a = y.minus(x) * (isNegative ? other.sum : other.difference)
        let b = y.plus(x) * (isNegative ? other.difference : other.sum)
        let c = t * other.scaledT
        let d = z * other.doubleZ
        let e = b.minus(a), h = b.plus(a), less = d.minus(c), more = d.plus(c)
        let f = isNegative ? more : less, g = isNegative ? less : more
        return EdwardsPoint(x: e * f, y: g * h, z: f * g, t: keepsT ? e * h : t)
    }

    @inline(__always)
    private func addingPrecomputed(_ other: Precomputed, isNegative: Bool = false, keepsT: Bool = true) -> EdwardsPoint {
        let a = y.minus(x) * (isNegative ? other.yPlusX : other.yMinusX)
        let b = y.plus(x) * (isNegative ? other.yMinusX : other.yPlusX)
        let c = t * other.xy2d
        let d = z.plus(z)
        let e = b.minus(a), h = b.plus(a), less = d.minus(c), more = d.plus(c)
        let f = isNegative ? more : less, g = isNegative ? less : more
        return EdwardsPoint(x: e * f, y: g * h, z: f * g, t: keepsT ? e * h : t)
    }

    @inline(__always)
    private func doubled(keepsT: Bool = true) -> EdwardsPoint {
        let a = x.squared, b = y.squared, c = z.squared
        let h = a.plus(b), e = h.minus(x.plus(y).squared), g = a.minus(b), f = c.plus(c).plus(g)
        return EdwardsPoint(x: e * f, y: g * h, z: f * g, t: keepsT ? e * h : t)
    }

    private func oddMultiples(_ count: Int) -> ContiguousArray<Addend> {
        let step = Addend(doubled())
        var result = ContiguousArray<Addend>()
        result.reserveCapacity(count)
        var current = self
        for index in 0 ..< count {
            result.append(Addend(current))
            if index + 1 < count { current = current.adding(step) }
        }
        return result
    }

    @inline(__always)
    private static func selectBase(_ table: borrowing ContiguousArray<Precomputed>, group: Int, digit: Int) -> Precomputed {
        let signInt = digit >> 63
        let absDigit = UInt64((digit ^ signInt) &- signInt)
        let signMask = UInt64(bitPattern: Int64(signInt))
        let base = group &* 8
        var selected = Precomputed.identity
        for offset in 0 ..< 8 {
            let diff = UInt64(offset &+ 1) ^ absDigit
            let mask = ((diff | (0 &- diff)) &>> 63) &- 1
            selected.replace(by: table[base + offset], where: mask)
        }
        let negated = Precomputed(yPlusX: selected.yMinusX, yMinusX: selected.yPlusX, xy2d: .zero - selected.xy2d)
        selected.replace(by: negated, where: signMask)
        return selected
    }

    static func baseMultiplied(bySecret scalar: [UInt64]) -> EdwardsPoint {
        baseMultiplied(bySecret: (scalar[0], scalar[1], scalar[2], scalar[3]))
    }

    static func baseMultiplied(bySecret scalar: (UInt64, UInt64, UInt64, UInt64)) -> EdwardsPoint {
        let comb = tables.baseComb
        precondition(comb.count == 256)
        var d0: UInt64 = 0, d1: UInt64 = 0, d2: UInt64 = 0, d3: UInt64 = 0
        var carry = 0
        for index in 0 ..< 64 {
            let word = index >= 48 ? scalar.3 : (index >= 32 ? scalar.2 : (index >= 16 ? scalar.1 : scalar.0))
            let shift = UInt64((index & 15) &* 4)
            let nibble = Int((word &>> shift) & 15) + carry
            carry = (nibble + 8) >> 4
            let signed = UInt64(bitPattern: Int64(nibble - (carry << 4))) & 15
            if index < 16 { d0 |= signed &<< shift }
            else if index < 32 { d1 |= signed &<< shift }
            else if index < 48 { d2 |= signed &<< shift }
            else { d3 |= signed &<< shift }
        }
        @inline(__always)
        func signedDigit(_ index: Int) -> Int {
            let word = index >= 48 ? d3 : (index >= 32 ? d2 : (index >= 16 ? d1 : d0))
            let raw = Int64(bitPattern: (word &>> UInt64((index & 15) &* 4)) & 15)
            return Int((raw &<< 60) &>> 60)
        }
        var sum = identity
        for group in 0 ..< 32 {
            let addend = selectBase(comb, group: group, digit: signedDigit(2 * group + 1))
            sum = sum.addingPrecomputed(addend, keepsT: group < 31)
        }
        sum = sum.doubled(keepsT: false).doubled(keepsT: false).doubled(keepsT: false).doubled()
        for group in 0 ..< 32 {
            let addend = selectBase(comb, group: group, digit: signedDigit(2 * group))
            sum = sum.addingPrecomputed(addend)
        }
        var topAddend = Precomputed.identity
        topAddend.replace(by: tables.topCarry, where: 0 &- UInt64(carry))
        return sum.addingPrecomputed(topAddend, keepsT: false)
    }

    static func baseMultiplied(by scalar: [UInt64], adding other: EdwardsPoint, multipliedBy otherScalar: [UInt64]) -> EdwardsPoint {
        baseMultiplied(by: (scalar[0], scalar[1], scalar[2], scalar[3]), adding: other, multipliedBy: (otherScalar[0], otherScalar[1], otherScalar[2], otherScalar[3]))
    }

    static func baseMultiplied(by scalar: (UInt64, UInt64, UInt64, UInt64), adding other: EdwardsPoint, multipliedBy otherScalar: (UInt64, UInt64, UInt64, UInt64)) -> EdwardsPoint {
        let digits = signedDigits(scalar, width: 8), otherDigits = signedDigits(otherScalar, width: 5)
        let multiples = other.oddMultiples(8), baseMultiples = tables.oddBaseMultiples
        var place = digits.count - 1
        while place >= 0 && digits[place] == 0 && otherDigits[place] == 0 {
            place -= 1
        }
        var sum = identity
        var hasPoint = false
        while place >= 0 {
            let digit = Int(digits[place]), otherDigit = Int(otherDigits[place])
            if hasPoint {
                sum = sum.doubled(keepsT: digit != 0 || otherDigit != 0)
            }
            if digit != 0 {
                sum = sum.addingPrecomputed(baseMultiples[(digit < 0 ? -digit : digit) >> 1], isNegative: digit < 0, keepsT: otherDigit != 0)
                hasPoint = true
            }
            if otherDigit != 0 {
                sum = sum.adding(multiples[(otherDigit < 0 ? -otherDigit : otherDigit) >> 1], isNegative: otherDigit < 0, keepsT: false)
                hasPoint = true
            }
            place -= 1
        }
        return sum
    }

    private static func signedDigits(_ scalar: (UInt64, UInt64, UInt64, UInt64), width: Int) -> ContiguousArray<Int16> {
        var digits = ContiguousArray<Int16>(repeating: 0, count: 257)
        let mask = (UInt64(1) << UInt64(width)) - 1
        let half = 1 << (width - 1)
        let full = 1 << width
        var place = 0, carry = 0
        while place < 257 {
            let wordIndex = place >> 6, shift = place & 63
            let w: UInt64 = wordIndex == 0 ? scalar.0 : (wordIndex == 1 ? scalar.1 : (wordIndex == 2 ? scalar.2 : (wordIndex == 3 ? scalar.3 : 0)))
            var window = w &>> UInt64(shift)
            if shift > 64 - width && wordIndex < 3 {
                let next: UInt64 = wordIndex == 0 ? scalar.1 : (wordIndex == 1 ? scalar.2 : scalar.3)
                window |= next &<< UInt64(64 - shift)
            }
            let value = Int(window & mask) + carry
            if (value & 1) == 0 {
                place += 1
                continue
            }
            if value >= half {
                carry = 1
                digits[place] = Int16(value - full)
            } else {
                carry = 0
                digits[place] = Int16(value)
            }
            place += width
        }
        return digits
    }
}
