import Foundation

public enum Ed25519 {
    public static let publicKeyBytes = 32
    private static let signatureBytes = 64

    private static let order: [UInt64] = [0x5812631a5cf5d3ed, 0x14def9dea2f79cd6, 0, 1 << 60]

    public static func isValidSignature(_ signature: Data, for message: Data, publicKey: Data) -> Bool {
        guard var verifier = Verifier(signature: signature, publicKey: publicKey) else { return false }
        verifier.update([UInt8](message))
        return verifier.isValid
    }

    public struct Verifier {
        private let commitment: [UInt64], response: [UInt64]
        private let key: EdwardsPoint
        private var digest = SHA512Digest.Stream()

        public init?(signature: Data, publicKey: Data) {
            guard signature.count == signatureBytes, publicKey.count == publicKeyBytes else { return nil }
            let signature = [UInt8](signature), publicKey = [UInt8](publicKey)
            (commitment, response) = (littleEndianWords(signature.prefix(32)), littleEndianWords(signature.suffix(32)))
            guard precedesOrder(response), let key = EdwardsPoint(words: littleEndianWords(publicKey[...])) else { return nil }
            self.key = key
            digest.update(signature.prefix(32) + publicKey)
        }

        public mutating func update(_ bytes: [UInt8]) { digest.update(bytes) }

        public var isValid: Bool {
            let challenge = reduced(littleEndianWords(digest.finalize()[...]))
            return EdwardsPoint.baseMultiplied(by: response, adding: key.negated, multipliedBy: challenge).words == commitment
        }
    }

    static func littleEndianWords(_ bytes: ArraySlice<UInt8>) -> [UInt64] {
        stride(from: bytes.startIndex, to: bytes.endIndex, by: 8).map { start in
            bytes[start..<start + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
    }

    private static func precedesOrder(_ scalar: [UInt64]) -> Bool {
        scalar.reversed().lexicographicallyPrecedes(order.reversed())
    }

    static func reduced(_ wide: [UInt64]) -> [UInt64] {
        let quotient = multiplied([UInt64](wide[3...]), barrett)[5...]
        let product = multiplied([UInt64](quotient), order)
        var remainder = [UInt64](wide[..<5])
        subtract(product, from: &remainder)
        for _ in 0..<2 {
            var difference = remainder
            let keepsRemainder = 0 &- subtract(order + [0], from: &difference)
            for index in 0..<5 { remainder[index] = remainder[index] & keepsRemainder | difference[index] & ~keepsRemainder }
        }
        return [UInt64](remainder[..<4])
    }

    private static let barrett: [UInt64] = [0xed9ce5a30a2c131b, 0x2106215d086329a7, 0xffffffffffffffeb, .max, 0xf]

    @discardableResult
    private static func subtract(_ other: [UInt64], from words: inout [UInt64]) -> UInt64 {
        var borrow: UInt64 = 0
        for index in words.indices {
            let (partial, below) = words[index].subtractingReportingOverflow(other[index])
            let (word, belowBorrow) = partial.subtractingReportingOverflow(borrow)
            words[index] = word
            borrow = (below ? 1 : 0) | (belowBorrow ? 1 : 0)
        }
        return borrow
    }

    private static func multiplied(_ left: [UInt64], _ right: [UInt64]) -> [UInt64] {
        var result = [UInt64](repeating: 0, count: left.count + right.count)
        for row in left.indices {
            var carry: UInt64 = 0
            for column in right.indices {
                let product = left[row].multipliedFullWidth(by: right[column])
                let (partial, over) = result[row + column].addingReportingOverflow(product.low)
                let (word, overCarry) = partial.addingReportingOverflow(carry)
                result[row + column] = word
                carry = product.high &+ (over ? 1 : 0) &+ (overCarry ? 1 : 0)
            }
            result[row + right.count] = carry
        }
        return result
    }

    static func product(_ left: [UInt64], _ right: [UInt64], adding term: [UInt64]) -> [UInt64] {
        var result = multiplied(left, right), carry: UInt64 = 0
        for index in result.indices {
            let (partial, over) = result[index].addingReportingOverflow(index < 4 ? term[index] : 0)
            let (word, overCarry) = partial.addingReportingOverflow(carry)
            result[index] = word
            carry = (over ? 1 : 0) | (overCarry ? 1 : 0)
        }
        return reduced(result)
    }
}

struct EdwardsPoint {
    struct Addend {
        fileprivate var sum, difference, doubleZ, scaledT: Curve25519Field

        fileprivate init(_ point: EdwardsPoint) {
            (sum, difference) = (point.y + point.x, point.y - point.x)
            (doubleZ, scaledT) = (point.z + point.z, point.t * doubleCoefficient)
        }

        fileprivate mutating func replace(by other: Addend, where mask: UInt64) {
            sum = sum.replaced(by: other.sum, where: mask)
            difference = difference.replaced(by: other.difference, where: mask)
            doubleZ = doubleZ.replaced(by: other.doubleZ, where: mask)
            scaledT = scaledT.replaced(by: other.scaledT, where: mask)
        }
    }

    static let identity = EdwardsPoint(x: .zero, y: .one, z: .one, t: .zero)
    static let base = EdwardsPoint(words: [0x6666666666666658] + [UInt64](repeating: 0x6666666666666666, count: 3))!

    private static let coefficient = (.zero - Curve25519Field(121665)) * Curve25519Field(121666).inverse
    private static let doubleCoefficient = coefficient + coefficient
    private static let squareRootOfMinusOne = Curve25519Field(2).fourthRoot.squared * Curve25519Field(2)
    private static let oddBaseMultiples = base.oddMultiples(32)
    private static let baseMultiples = (0..<15).reduce(into: [identity]) { $0.append($0[$1].adding(Addend(base))) }.map(Addend.init)

    private let x, y, z, t: Curve25519Field

    private init(x: Curve25519Field, y: Curve25519Field, z: Curve25519Field, t: Curve25519Field) {
        self.x = x
        self.y = y
        self.z = z
        self.t = t
    }

    init?(words: [UInt64]) {
        let y = Curve25519Field(words: words)
        let square = y.squared, top = square - .one, bottom = Self.coefficient * square + .one
        let cube = bottom.squared * bottom
        var x = top * cube * (top * cube.squared * bottom).fourthRoot
        let check = bottom * x.squared
        if check != top {
            guard check == .zero - top else { return nil }
            x = x * Self.squareRootOfMinusOne
        }
        let isNegative = words[3] >> 63 == 1
        if x.isOdd != isNegative { x = .zero - x }
        guard x.isOdd == isNegative, y.words == [words[0], words[1], words[2], words[3] & .max >> 1] else { return nil }
        self.init(x: x, y: y, z: .one, t: x * y)
    }

    var words: [UInt64] {
        let inverse = z.inverse
        var words = (y * inverse).words
        words[3] |= (x * inverse).isOdd ? 1 << 63 : 0
        return words
    }

    var negated: EdwardsPoint {
        EdwardsPoint(x: .zero - x, y: y, z: z, t: .zero - t)
    }

    private func adding(_ other: Addend, isNegative: Bool = false) -> EdwardsPoint {
        let a = y.minus(x) * (isNegative ? other.sum : other.difference), b = y.plus(x) * (isNegative ? other.difference : other.sum)
        let c = t * other.scaledT, d = z * other.doubleZ
        let e = b.minus(a), h = b.plus(a), less = d.minus(c), more = d.plus(c)
        let f = isNegative ? more : less, g = isNegative ? less : more
        return EdwardsPoint(x: e * f, y: g * h, z: f * g, t: e * h)
    }

    private func doubled(keepsT: Bool = true) -> EdwardsPoint {
        let a = x.squared, b = y.squared, c = z.squared
        let h = a.plus(b), e = h.minus(x.plus(y).squared), g = a.minus(b), f = c.plus(c).plus(g)
        return EdwardsPoint(x: e * f, y: g * h, z: f * g, t: keepsT ? e * h : t)
    }

    private func oddMultiples(_ count: Int) -> [Addend] {
        let step = Addend(doubled())
        return (1..<count).reduce(into: [self]) { multiples, _ in multiples.append(multiples[multiples.count - 1].adding(step)) }.map(Addend.init)
    }

    static func baseMultiplied(bySecret scalar: [UInt64]) -> EdwardsPoint {
        (0..<64).reversed().reduce(.identity) { sum, place in
            let digit = scalar[place / 16] >> UInt64(place % 16 * 4) & 15
            var addend = baseMultiples[0]
            for index in 1..<16 {
                let other = UInt64(index) ^ digit
                addend.replace(by: baseMultiples[index], where: ((other | (0 &- other)) >> 63) &- 1)
            }
            return sum.doubled(keepsT: false).doubled(keepsT: false).doubled(keepsT: false).doubled().adding(addend)
        }
    }

    static func baseMultiplied(by scalar: [UInt64], adding other: EdwardsPoint, multipliedBy otherScalar: [UInt64]) -> EdwardsPoint {
        let digits = scalar.signedDigits(width: 7), otherDigits = otherScalar.signedDigits(width: 5)
        let multiples = other.oddMultiples(8), baseMultiples = oddBaseMultiples
        var sum = identity
        for place in (0..<digits.count).reversed() {
            let digit = Int(digits[place]), otherDigit = Int(otherDigits[place])
            sum = sum.doubled(keepsT: digit != 0 || otherDigit != 0)
            if digit != 0 { sum = sum.adding(baseMultiples[abs(digit) / 2], isNegative: digit < 0) }
            if otherDigit != 0 { sum = sum.adding(multiples[abs(otherDigit) / 2], isNegative: otherDigit < 0) }
        }
        return sum
    }
}

private extension Array where Element == UInt64 {
    func signedDigits(width: Int) -> [Int8] {
        var digits = [Int8](repeating: 0, count: 257), place = 0, carry = 0
        while place < 257 {
            let word = place / 64, shift = place % 64
            var window = word < count ? self[word] >> UInt64(shift) : 0
            if shift > 64 - width, word + 1 < count { window |= self[word + 1] << UInt64(64 - shift) }
            let value = Int(window & (1 << UInt64(width) - 1)) + carry
            guard value & 1 == 1 else {
                place += 1
                continue
            }
            carry = value >> (width - 1)
            digits[place] = Int8(value - carry << width)
            place += width
        }
        return digits
    }
}
