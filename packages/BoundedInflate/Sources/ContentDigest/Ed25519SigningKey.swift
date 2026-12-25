import Foundation

extension Ed25519 {
    public struct SigningKey {
        public static let byteCount = 32

        public let rawRepresentation: Data
        public let publicKey: Data
        private let scalar: [UInt64]
        private let prefix: [UInt8]

        public init() {
            var generator = SystemRandomNumberGenerator()
            self.init(seed: (0..<Self.byteCount).map { _ in UInt8.random(in: 0...255, using: &generator) })
        }

        public init?(rawRepresentation: Data) {
            guard rawRepresentation.count == Self.byteCount else { return nil }
            self.init(seed: [UInt8](rawRepresentation))
        }

        private init(seed: [UInt8]) {
            var digest = SHA512Digest.hash(seed)
            digest[0] &= 248
            digest[31] = digest[31] & 127 | 64
            scalar = Ed25519.littleEndianWords(digest[..<32])
            prefix = Array(digest[32...])
            rawRepresentation = Data(seed)
            publicKey = Data(EdwardsPoint.baseMultiplied(bySecret: scalar).words.littleEndianBytes)
        }

        public func signature(for message: Data) -> Data {
            let nonce = Ed25519.reduced(Ed25519.littleEndianWords(SHA512Digest.hash(prefix + message)[...]))
            let commitment = EdwardsPoint.baseMultiplied(bySecret: nonce).words.littleEndianBytes
            let challenge = Ed25519.reduced(Ed25519.littleEndianWords(SHA512Digest.hash(commitment + publicKey + message)[...]))
            return Data(commitment + Ed25519.product(challenge, scalar, adding: nonce).littleEndianBytes)
        }

        public func sharedSecret(with publicKey: Data) -> Data? {
            guard publicKey.count == Ed25519.publicKeyBytes else { return nil }
            let y = Curve25519Field(words: Ed25519.littleEndianWords([UInt8](publicKey)[...]))
            let u = (.one + y) * (.one - y).inverse
            let secret = MontgomeryPoint.multiple(of: u, bySecret: scalar).words
            return secret.reduce(0, |) == 0 ? nil : Data(secret.littleEndianBytes)
        }
    }
}

private extension Array where Element == UInt64 {
    var littleEndianBytes: [UInt8] {
        flatMap { word in (0..<8).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } }
    }
}
