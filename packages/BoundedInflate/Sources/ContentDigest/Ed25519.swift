import Foundation
import TelegramRust

public enum Ed25519 {
    public static let publicKeyBytes = 32
    private static let signatureBytes = 64

    public static func isValidSignature(_ signature: Data, for message: Data, publicKey: Data) -> Bool {
        guard let verifier = Verifier(signature: signature, publicKey: publicKey) else { return false }
        verifier.update([UInt8](message))
        return verifier.isValid
    }

    public final class Verifier {
        private let id: UInt64

        public init?(signature: Data, publicKey: Data) {
            let input = [UInt8](signature + publicKey)
            guard signature.count == signatureBytes, let id = telegram_signature_open(0, input, input.count).object else { return nil }
            self.id = id
        }

        deinit { _ = loom_bridge_free(id) }

        public func update(_ bytes: [UInt8]) {
            var none: [UInt8] = []
            _ = telegram_signature_update(id, bytes, bytes.count, &none, 0)
        }

        public var isValid: Bool {
            var none: [UInt8] = []
            return telegram_signature_check(id, none, 0, &none, 0) == TELEGRAM_RUST_DONE
        }
    }
}
