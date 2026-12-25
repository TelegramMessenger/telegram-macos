import Foundation

extension Ed25519 {
    public struct SigningKey {
        public static let byteCount = 32

        public let rawRepresentation: Data
        public let publicKey: Data
        private let publicKeyBytes: [UInt8]
        private let scalar: (UInt64, UInt64, UInt64, UInt64)
        private let prefix: [UInt8]

        public init() {
            var generator = SystemRandomNumberGenerator()
            self.init(seed: (0 ..< Self.byteCount).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
        }

        public init?(rawRepresentation: Data) {
            guard rawRepresentation.count == Self.byteCount else { return nil }
            self.init(seed: [UInt8](rawRepresentation))
        }

        private init(seed: [UInt8]) {
            var digest = SHA512Digest.hash(seed)
            digest[0] &= 248
            digest[31] = digest[31] & 127 | 64
            scalar = (Ed25519.word(digest, 0), Ed25519.word(digest, 8), Ed25519.word(digest, 16), Ed25519.word(digest, 24))
            prefix = Array(digest[32...])
            rawRepresentation = Data(seed)
            let bytes = Self.littleEndianBytes(EdwardsPoint.baseMultiplied(bySecret: scalar).wordTuple)
            publicKeyBytes = bytes
            publicKey = Data(bytes)
        }

        public func signature(for message: Data) -> Data {
            var nonceHasher = SHA512Digest.Hasher()
            nonceHasher.update(prefix)
            nonceHasher.update(message)
            let nonceDigest = nonceHasher.finalize()
            let nonce = Ed25519.reducedTuple(
                Ed25519.word(nonceDigest, 0), Ed25519.word(nonceDigest, 8), Ed25519.word(nonceDigest, 16), Ed25519.word(nonceDigest, 24),
                Ed25519.word(nonceDigest, 32), Ed25519.word(nonceDigest, 40), Ed25519.word(nonceDigest, 48), Ed25519.word(nonceDigest, 56)
            )
            let commitment = Self.littleEndianBytes(EdwardsPoint.baseMultiplied(bySecret: nonce).wordTuple)
            var challengeHasher = SHA512Digest.Hasher()
            challengeHasher.update(commitment)
            challengeHasher.update(publicKeyBytes)
            challengeHasher.update(message)
            let challengeDigest = challengeHasher.finalize()
            let challenge = Ed25519.reducedTuple(
                Ed25519.word(challengeDigest, 0), Ed25519.word(challengeDigest, 8), Ed25519.word(challengeDigest, 16), Ed25519.word(challengeDigest, 24),
                Ed25519.word(challengeDigest, 32), Ed25519.word(challengeDigest, 40), Ed25519.word(challengeDigest, 48), Ed25519.word(challengeDigest, 56)
            )
            let response = Ed25519.productTuple(challenge, scalar, adding: nonce)
            var out = [UInt8](repeating: 0, count: 64)
            for i in 0 ..< 32 { out[i] = commitment[i] }
            Self.writeLittleEndian(response, into: &out, at: 32)
            return Data(out)
        }

        public func sharedSecret(with publicKey: Data) -> Data? {
            guard publicKey.count == Ed25519.publicKeyBytes else { return nil }
            let bytes = [UInt8](publicKey)
            let y = Curve25519Field(w0: Ed25519.word(bytes, 0), w1: Ed25519.word(bytes, 8), w2: Ed25519.word(bytes, 16), w3: Ed25519.word(bytes, 24))
            let u = (.one + y) * (.one - y).inverse
            let secret = MontgomeryPoint.multiple(of: u, bySecret: [scalar.0, scalar.1, scalar.2, scalar.3]).wordTuple
            guard (secret.0 | secret.1 | secret.2 | secret.3) != 0 else { return nil }
            return Data(Self.littleEndianBytes(secret))
        }

        private static func littleEndianBytes(_ words: (UInt64, UInt64, UInt64, UInt64)) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: 32)
            writeLittleEndian(words, into: &out, at: 0)
            return out
        }

        private static func writeLittleEndian(_ words: (UInt64, UInt64, UInt64, UInt64), into out: inout [UInt8], at offset: Int) {
            let list = [words.0, words.1, words.2, words.3]
            for index in 0 ..< 4 {
                let w = list[index]
                let base = offset + index * 8
                out[base] = UInt8(truncatingIfNeeded: w)
                out[base + 1] = UInt8(truncatingIfNeeded: w &>> 8)
                out[base + 2] = UInt8(truncatingIfNeeded: w &>> 16)
                out[base + 3] = UInt8(truncatingIfNeeded: w &>> 24)
                out[base + 4] = UInt8(truncatingIfNeeded: w &>> 32)
                out[base + 5] = UInt8(truncatingIfNeeded: w &>> 40)
                out[base + 6] = UInt8(truncatingIfNeeded: w &>> 48)
                out[base + 7] = UInt8(truncatingIfNeeded: w &>> 56)
            }
        }
    }
}
