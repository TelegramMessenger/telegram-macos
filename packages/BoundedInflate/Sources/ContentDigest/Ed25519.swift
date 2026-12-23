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

    private static func littleEndianWords(_ bytes: ArraySlice<UInt8>) -> [UInt64] {
        stride(from: bytes.startIndex, to: bytes.endIndex, by: 8).map { start in
            bytes[start..<start + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
    }

    private static func precedesOrder(_ scalar: [UInt64]) -> Bool {
        scalar.reversed().lexicographicallyPrecedes(order.reversed())
    }

    private static func reduced(_ wide: [UInt64]) -> [UInt64] {
        var remainder = [UInt64](repeating: 0, count: 4)
        for bit in wide.bitsFromTop {
            var carry: UInt64 = bit ? 1 : 0
            for index in 0..<4 {
                (remainder[index], carry) = (remainder[index] << 1 | carry, remainder[index] >> 63)
            }
            guard !precedesOrder(remainder) else { continue }
            var borrow = false
            for index in 0..<4 {
                let (partial, below) = remainder[index].subtractingReportingOverflow(order[index])
                let (difference, belowBorrow) = partial.subtractingReportingOverflow(borrow ? 1 : 0)
                (remainder[index], borrow) = (difference, below || belowBorrow)
            }
        }
        return remainder
    }
}

private struct EdwardsPoint {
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
