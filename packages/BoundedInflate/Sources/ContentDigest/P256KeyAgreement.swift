public final class P256KeyAgreement {
    public let x, y: [UInt8]
    private let scalar: WipedBytes

    init?(scalar: [UInt8]) {
        guard let point = DigestStep.agreementPublicKey.answer([scalar[...]], count: 64) else { return nil }
        (x, y) = (Array(point[..<32]), Array(point[32...]))
        self.scalar = WipedBytes(scalar)
    }

    public static func ephemeral() -> P256KeyAgreement {
        var generator = SystemRandomNumberGenerator()
        while true {
            if let key = P256KeyAgreement(scalar: (0 ..< 32).map { _ in generator.next() }) { return key }
        }
    }

    public func sharedSecret(x: [UInt8], y: [UInt8]) -> WipedBytes? {
        guard x.count == y.count else { return nil }
        return DigestStep.agreementSharedSecret.answer([scalar.bytes[...], x[...], y[...]], count: 32).map(WipedBytes.init)
    }
}
