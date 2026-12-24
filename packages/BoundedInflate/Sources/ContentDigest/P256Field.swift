struct P256Field: Equatable {
    static let byteCount = 32
    static let zero = P256Field(digits: SIMD8())
    static let one = P256Field(plain: SIMD8(1, 0, 0, 0, 0, 0, 0, 0))

    private static let digitMask: UInt64 = 0xffff_ffff
    private static let prime = SIMD8<UInt64>(0xffff_ffff, 0xffff_ffff, 0xffff_ffff, 0, 0, 0, 1, 0xffff_ffff)
    private static let squaredRadix = P256Field(digits: SIMD8(3, 0, 0xffff_ffff, 0xffff_fffb, 0xffff_fffe, 0xffff_ffff, 0xffff_fffd, 4))

    private let digits: SIMD8<UInt64>

    private init(digits: SIMD8<UInt64>) {
        self.digits = digits
    }

    private init(plain digits: SIMD8<UInt64>) {
        self = P256Field(digits: digits) * Self.squaredRadix
    }

    private init(reducing digits: SIMD8<UInt64>, carry: UInt64) {
        let (difference, borrow) = Self.difference(digits, Self.prime)
        let keeps = SIMD8(repeating: 0 &- (borrow & ~carry))
        self.digits = digits & keeps | difference & ~keeps
    }

    init?(bytes: [UInt8]) {
        guard bytes.count == Self.byteCount else { return nil }
        var digits = SIMD8<UInt64>()
        for (index, byte) in bytes.reversed().enumerated() {
            digits[index / 4] |= UInt64(byte) << UInt64(index % 4 * 8)
        }
        guard Self.difference(digits, Self.prime).borrow == 1 else { return nil }
        self.init(plain: digits)
    }

    var bytes: [UInt8] {
        let plain = (self * P256Field(digits: SIMD8(1, 0, 0, 0, 0, 0, 0, 0))).digits
        return (0 ..< Self.byteCount).reversed().map { UInt8(truncatingIfNeeded: plain[$0 / 4] >> UInt64($0 % 4 * 8)) }
    }

    var inverse: P256Field {
        var exponent = Self.prime
        exponent[0] -= 2
        return (0 ..< 256).reversed().reduce(.one) { power, bit in
            let square = power * power
            return exponent[bit / 32] >> UInt64(bit % 32) & 1 == 1 ? square * self : square
        }
    }

    func replaced(by other: P256Field, where mask: UInt64) -> P256Field {
        P256Field(digits: digits & SIMD8(repeating: ~mask) | other.digits & SIMD8(repeating: mask))
    }

    static func + (left: P256Field, right: P256Field) -> P256Field {
        var sum = left.digits &+ right.digits, carry: UInt64 = 0
        for index in 0 ..< 8 {
            let digit = sum[index] &+ carry
            sum[index] = digit & digitMask
            carry = digit >> 32
        }
        return P256Field(reducing: sum, carry: carry)
    }

    static func - (left: P256Field, right: P256Field) -> P256Field {
        left + P256Field(digits: difference(prime, right.digits).digits)
    }

    static func * (left: P256Field, right: P256Field) -> P256Field {
        let prime = Self.prime
        var sum = SIMD8<UInt64>(), top: UInt64 = 0
        for row in 0 ..< 8 {
            var carry: UInt64 = 0
            for column in 0 ..< 8 {
                let digit = sum[column] &+ left.digits[column] &* right.digits[row] &+ carry
                sum[column] = digit & digitMask
                carry = digit >> 32
            }
            top &+= carry
            let quotient = sum[0]
            carry = quotient
            for column in 1 ..< 8 {
                let digit = sum[column] &+ quotient &* prime[column] &+ carry
                sum[column - 1] = digit & digitMask
                carry = digit >> 32
            }
            top &+= carry
            sum[7] = top & digitMask
            top >>= 32
        }
        return P256Field(reducing: sum, carry: top)
    }

    private static func difference(_ left: SIMD8<UInt64>, _ right: SIMD8<UInt64>) -> (digits: SIMD8<UInt64>, borrow: UInt64) {
        var digits = left &- right, borrow: UInt64 = 0
        for index in 0 ..< 8 {
            let digit = digits[index] &- borrow
            digits[index] = digit & digitMask
            borrow = digit >> 63
        }
        return (digits, borrow)
    }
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

    private let x, y, z: P256Field

    private init(x: P256Field, y: P256Field, z: P256Field) {
        (self.x, self.y, self.z) = (x, y, z)
    }

    init?(x: [UInt8], y: [UInt8]) {
        guard let x = P256Field(bytes: x), let y = P256Field(bytes: y) else { return nil }
        let threeX = x + x + x
        guard y * y == x * x * x - threeX + Self.coefficient else { return nil }
        self.init(x: x, y: y, z: .one)
    }

    var coordinates: (x: [UInt8], y: [UInt8])? {
        guard z != .zero else { return nil }
        let inverse = z.inverse
        return ((x * inverse).bytes, (y * inverse).bytes)
    }

    static func + (left: P256Point, right: P256Point) -> P256Point {
        let xx = left.x * right.x, yy = left.y * right.y, zz = left.z * right.z
        let xy = (left.x + left.y) * (right.x + right.y) - xx - yy
        let yz = (left.y + left.z) * (right.y + right.z) - yy - zz
        let xz = (left.x + left.z) * (right.x + right.z) - xx - zz
        let threeZZ = zz + zz + zz
        let slope = xz - coefficient * zz, offset = coefficient * xz - threeZZ - xx
        let threeSlopes = slope + slope + slope, threeOffsets = offset + offset + offset
        let sum = yy + threeSlopes, difference = yy - threeSlopes
        let spread = xx + xx + xx - threeZZ
        return P256Point(x: xy * sum - yz * threeOffsets, y: sum * difference + spread * threeOffsets, z: yz * difference + xy * spread)
    }

    func multiplied(bySecret scalar: [UInt8]) -> P256Point {
        (0 ..< 256).reduce(.identity) { sum, bit in
            let doubled = sum + sum, added = doubled + self
            let mask = 0 &- UInt64(scalar[bit / 8] >> UInt8(7 - bit % 8) & 1)
            return P256Point(x: doubled.x.replaced(by: added.x, where: mask), y: doubled.y.replaced(by: added.y, where: mask), z: doubled.z.replaced(by: added.z, where: mask))
        }
    }
}
