public final class P256KeyAgreement: SecretHolder {
    private static let order: [UInt8] = [
        0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xbc, 0xe6, 0xfa, 0xad, 0xa7, 0x17, 0x9e, 0x84, 0xf3, 0xb9, 0xca, 0xc2, 0xfc, 0x63, 0x25, 0x51,
    ]

    public let x, y: [UInt8]
    private var scalar: [UInt8]

    init?(scalar: [UInt8]) {
        guard scalar.count == Self.order.count,
              scalar.indices.reversed().reduce(0, { ($0 + Int(scalar[$1]) - Int(Self.order[$1])) >> 8 }) < 0,
              let publicKey = P256Point.base.multiplied(bySecret: scalar).coordinates else { return nil }
        (x, y) = publicKey
        self.scalar = scalar
    }

    deinit {
        scalar.overwrite(with: 0)
    }

    public static func ephemeral() -> P256KeyAgreement {
        var generator = SystemRandomNumberGenerator()
        while true {
            if let key = P256KeyAgreement(scalar: order.map { _ in generator.next() }) { return key }
        }
    }

    public func sharedSecret(x: [UInt8], y: [UInt8]) -> WipedBytes? {
        (P256Point(x: x, y: y)?.multiplied(bySecret: scalar).coordinates?.x).map(WipedBytes.init)
    }
}
