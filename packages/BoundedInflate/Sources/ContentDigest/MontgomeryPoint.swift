struct MontgomeryPoint {
    private static let coefficient = Curve25519Field(121665)

    private let x, z: Curve25519Field

    static func multiple(of u: Curve25519Field, bySecret scalar: [UInt64]) -> Curve25519Field {
        var lower = MontgomeryPoint(x: .one, z: .zero), upper = MontgomeryPoint(x: u, z: .one)
        for bit in (0..<255).reversed() {
            let mask = 0 &- (scalar[bit / 64] >> UInt64(bit % 64) & 1)
            let sum = lower.adding(upper, difference: u)
            let doubled = lower.replaced(by: upper, where: mask).doubled
            lower = doubled.replaced(by: sum, where: mask)
            upper = sum.replaced(by: doubled, where: mask)
        }
        return lower.x * lower.z.inverse
    }

    private var doubled: MontgomeryPoint {
        let sum = x + z, difference = x - z
        let sumSquare = sum * sum, differenceSquare = difference * difference
        let product = sumSquare - differenceSquare
        return MontgomeryPoint(x: sumSquare * differenceSquare, z: product * (sumSquare + Self.coefficient * product))
    }

    private func adding(_ other: MontgomeryPoint, difference u: Curve25519Field) -> MontgomeryPoint {
        let first = (x + z) * (other.x - other.z), second = (x - z) * (other.x + other.z)
        let sum = first + second, difference = first - second
        return MontgomeryPoint(x: sum * sum, z: u * (difference * difference))
    }

    private func replaced(by other: MontgomeryPoint, where mask: UInt64) -> MontgomeryPoint {
        MontgomeryPoint(x: x.replaced(by: other.x, where: mask), z: z.replaced(by: other.z, where: mask))
    }
}
