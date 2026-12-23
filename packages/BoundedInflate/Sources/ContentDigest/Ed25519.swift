import Foundation

public enum Ed25519 {
    public static let publicKeyBytes = 32
    private static let signatureBytes = 64

    private static let order: [UInt64] = [0x5812631a5cf5d3ed, 0x14def9dea2f79cd6, 0, 1 << 60]

    public static func isValidSignature(_ signature: Data, for message: Data, publicKey: Data) -> Bool {
        guard signature.count == signatureBytes, publicKey.count == publicKeyBytes else { return false }
        let signature = [UInt8](signature), publicKey = [UInt8](publicKey)
        let commitment = littleEndianWords(signature.prefix(32)), response = littleEndianWords(signature.suffix(32))
        guard precedesOrder(response), let key = EdwardsPoint(words: littleEndianWords(publicKey[...])) else { return false }
        let digest = SHA512Digest.hash(signature.prefix(32) + publicKey + message)
        let challenge = reduced(littleEndianWords(digest[...]))
        return EdwardsPoint.base.multiplied(by: response, adding: key.negated, multipliedBy: challenge).words == commitment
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
        var remainder = [UInt64](repeating: 0, count: 4), difference = remainder
        for bit in (0..<wide.count * 64).reversed() {
            var carry = wide[bit / 64] >> UInt64(bit % 64) & 1
            for index in 0..<4 {
                (remainder[index], carry) = (remainder[index] << 1 | carry, remainder[index] >> 63)
            }
            var borrow: UInt64 = 0
            for index in 0..<4 {
                let (partial, below) = remainder[index].subtractingReportingOverflow(order[index])
                let (word, belowBorrow) = partial.subtractingReportingOverflow(borrow)
                difference[index] = word
                borrow = (below ? 1 : 0) | (belowBorrow ? 1 : 0)
            }
            let keepsRemainder = 0 &- borrow
            for index in 0..<4 {
                remainder[index] = remainder[index] & keepsRemainder | difference[index] & ~keepsRemainder
            }
        }
        return remainder
    }

    static func product(_ left: [UInt64], _ right: [UInt64], adding term: [UInt64]) -> [UInt64] {
        var result = term + [0, 0, 0, 0]
        for row in 0..<4 {
            var carry: UInt64 = 0
            for column in 0..<4 {
                let product = left[row].multipliedFullWidth(by: right[column])
                let (partial, over) = result[row + column].addingReportingOverflow(product.low)
                let (word, overCarry) = partial.addingReportingOverflow(carry)
                result[row + column] = word
                carry = product.high &+ (over ? 1 : 0) &+ (overCarry ? 1 : 0)
            }
            var index = row + 4
            while index < 8 {
                let (word, over) = result[index].addingReportingOverflow(carry)
                result[index] = word
                carry = over ? 1 : 0
                index += 1
            }
        }
        return reduced(result)
    }
}

struct EdwardsPoint {
    static let identity = EdwardsPoint(x: .zero, y: .one, z: .one, t: .zero)
    static let base = EdwardsPoint(words: [0x6666666666666658] + [UInt64](repeating: 0x6666666666666666, count: 3))!

    private static let coefficient = (.zero - Curve25519Field(121665)) * Curve25519Field(121666).inverse
    private static let doubleCoefficient = coefficient + coefficient
    private static let squareRootExponent: [UInt64] = [.max - 1, .max, .max, .max >> 4]
    private static let fourthRootExponent: [UInt64] = [.max - 4, .max, .max, .max >> 3]
    private static let squareRootOfMinusOne = Curve25519Field(2).raised(to: fourthRootExponent)

    private let x, y, z, t: Curve25519Field

    private init(x: Curve25519Field, y: Curve25519Field, z: Curve25519Field, t: Curve25519Field) {
        self.x = x
        self.y = y
        self.z = z
        self.t = t
    }

    init?(words: [UInt64]) {
        let y = Curve25519Field(words: words)
        let square = y * y
        let xSquare = (square - .one) * (Self.coefficient * square + .one).inverse
        var x = xSquare.raised(to: Self.squareRootExponent)
        if x * x != xSquare { x = x * Self.squareRootOfMinusOne }
        guard x * x == xSquare else { return nil }
        if x.isOdd != (words[3] >> 63 == 1) { x = .zero - x }
        self.init(x: x, y: y, z: .one, t: x * y)
        guard self.words == words else { return nil }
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

    static func + (left: EdwardsPoint, right: EdwardsPoint) -> EdwardsPoint {
        let differences = (left.y - left.x) * (right.y - right.x)
        let sums = (left.y + left.x) * (right.y + right.x)
        let t = left.t * right.t * doubleCoefficient
        let halfZ = left.z * right.z
        let z = halfZ + halfZ
        let e = sums - differences, f = z - t, g = z + t, h = sums + differences
        return EdwardsPoint(x: e * f, y: g * h, z: f * g, t: e * h)
    }

    func multiplied(bySecret scalar: [UInt64]) -> EdwardsPoint {
        (0..<256).reversed().reduce(.identity) { sum, bit in
            let doubled = sum + sum, added = doubled + self
            let mask = 0 &- (scalar[bit / 64] >> UInt64(bit % 64) & 1)
            return EdwardsPoint(x: doubled.x.replaced(by: added.x, where: mask), y: doubled.y.replaced(by: added.y, where: mask),
                                z: doubled.z.replaced(by: added.z, where: mask), t: doubled.t.replaced(by: added.t, where: mask))
        }
    }

    func multiplied(by scalar: [UInt64], adding other: EdwardsPoint, multipliedBy otherScalar: [UInt64]) -> EdwardsPoint {
        let both = self + other
        return zip(scalar.bitsFromTop, otherScalar.bitsFromTop).reduce(.identity) { sum, bits in
            let doubled = sum + sum
            switch bits {
            case (true, true): return doubled + both
            case (true, false): return doubled + self
            case (false, true): return doubled + other
            case (false, false): return doubled
            }
        }
    }
}

extension Array where Element == UInt64 {
    var bitsFromTop: [Bool] {
        reversed().flatMap { word in (0..<64).reversed().map { word >> $0 & 1 == 1 } }
    }
}
