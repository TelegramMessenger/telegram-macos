import Foundation

extension Ed25519 {
    public struct SigningKey {
        public static let byteCount = 32

        public let rawRepresentation: Data
        public let publicKey: Data
        private let seed: WipedBytes

        public init() {
            var generator = SystemRandomNumberGenerator()
            self.init(seed: (0..<Self.byteCount).map { _ in UInt8.random(in: 0...255, using: &generator) })!
        }

        public init?(rawRepresentation: Data) {
            self.init(seed: [UInt8](rawRepresentation))
        }

        private init?(seed: [UInt8]) {
            guard let publicKey = DigestStep.signingPublicKey.answer([seed[...]], count: Ed25519.publicKeyBytes) else { return nil }
            rawRepresentation = Data(seed)
            self.publicKey = Data(publicKey)
            self.seed = WipedBytes(seed)
        }

        public func signature(for message: Data) -> Data {
            Data(DigestStep.sign.answer([seed.bytes[...], [UInt8](publicKey)[...], [UInt8](message)[...]], count: 64)!)
        }

        public func sharedSecret(with publicKey: Data) -> Data? {
            DigestStep.signingSharedSecret.answer([seed.bytes[...], [UInt8](publicKey)[...]], count: 32).map { Data($0) }
        }
    }
}
