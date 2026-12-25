struct MontgomeryPoint {
    private static let coefficient: UInt64 = 121665

    static func multiple(of u: Curve25519Field, bySecret scalar: [UInt64]) -> Curve25519Field {
        let s0 = scalar[0], s1 = scalar[1], s2 = scalar[2], s3 = scalar[3]
        var x2 = Curve25519Field.one, z2 = Curve25519Field.zero
        var x3 = u, z3 = Curve25519Field.one
        var swapState: UInt64 = 0
        var bit = 254
        while bit >= 0 {
            let word = bit >= 192 ? s3 : (bit >= 128 ? s2 : (bit >= 64 ? s1 : s0))
            let current = (word &>> UInt64(bit & 63)) & 1
            let swapMask = 0 &- (swapState ^ current)
            swapState = current
            Curve25519Field.swap(&x2, &x3, where: swapMask)
            Curve25519Field.swap(&z2, &z3, where: swapMask)

            let a = x2.plus(z2)
            let aa = a.squared
            let b = x2.minus(z2)
            let bb = b.squared
            let e = aa.minus(bb)
            let c = x3.plus(z3)
            let d = x3.minus(z3)
            let da = d * a
            let cb = c * b
            x3 = da.plus(cb).squared
            z3 = u * da.minus(cb).squared
            x2 = aa * bb
            z2 = e * aa.plus(e.scaled(bySmall: Self.coefficient))
            bit -= 1
        }
        let finalMask = 0 &- swapState
        Curve25519Field.swap(&x2, &x3, where: finalMask)
        Curve25519Field.swap(&z2, &z3, where: finalMask)
        return x2 * z2.inverse
    }
}
