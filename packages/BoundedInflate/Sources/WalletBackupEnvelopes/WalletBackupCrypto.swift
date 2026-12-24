import ContentDigest
import Foundation

public enum WalletBackupCryptoError: Error {
    case invalidInput
    case keyAgreement
    case encryption
    case decryption
    case invalidPayload
}

public enum WalletBackupCrypto {
    static let shareCount = 3
    static let secretBytes = 215
    static let sharePrefix: [UInt8] = [0x08, 0xdd, 0x90, 0x8b, 0xd7]

    public static func encryptSecret(_ secret: Data, holderPublicKeys: [Data]) throws -> [Data] {
        guard secret.count == secretBytes, holderPublicKeys.count == shareCount,
              holderPublicKeys.allSatisfy({ $0.count == Ed25519.publicKeyBytes }) else { throw WalletBackupCryptoError.invalidInput }
        let first = [UInt8].random(count: secretBytes), second = [UInt8].random(count: secretBytes)
        let shares = [first, second, combine([[UInt8](secret), first, second])]
        return try zip(shares, holderPublicKeys).map { share, holder in
            guard let envelope = WalletBackupEnvelope.seal(sharePrefix + share, for: holder) else { throw WalletBackupCryptoError.encryption }
            return envelope
        }
    }

    public static func encryptSecretForBackup(_ secret: Data, holderPublicKeys: [Data]) -> [Data]? {
        try? encryptSecret(secret, holderPublicKeys: holderPublicKeys)
    }

    static func combine(_ shares: [[UInt8]]) -> [UInt8] {
        shares[0].indices.map { index in shares.reduce(0) { $0 ^ $1[index] } }
    }
}

public final class WalletBackupCryptoKeyPair {
    private let key: Ed25519.SigningKey

    public var publicKey: Data { key.publicKey }

    init(key: Ed25519.SigningKey) {
        self.key = key
    }

    public static func generateKeyPair() -> WalletBackupCryptoKeyPair? {
        WalletBackupCryptoKeyPair(key: Ed25519.SigningKey())
    }

    public func decryptAndCombineEnvelopes(_ envelopes: [Data]) throws -> Data {
        let shares = try Self.ordered(envelopes).map { envelope -> [UInt8] in
            guard let secret = key.sharedSecret(with: envelope.publicKey) else { throw WalletBackupCryptoError.keyAgreement }
            guard let share = MessageCipher(sharedSecret: [UInt8](secret)).decrypt(envelope.ciphertext) else {
                throw WalletBackupCryptoError.decryption
            }
            guard share.count == WalletBackupCrypto.sharePrefix.count + WalletBackupCrypto.secretBytes else {
                throw WalletBackupCryptoError.invalidPayload
            }
            return share
        }
        let payload = WalletBackupCrypto.combine(shares)
        guard payload.starts(with: WalletBackupCrypto.sharePrefix) else { throw WalletBackupCryptoError.invalidPayload }
        return Data(payload.dropFirst(WalletBackupCrypto.sharePrefix.count))
    }

    public func decryptAndCombineBackupEnvelopes(_ envelopes: [Data]) -> Data? {
        do {
            return try decryptAndCombineEnvelopes(envelopes)
        } catch {
            #if DEBUG
            NSLog("Wallet backup decryption failed: \(error)")
            #endif
            return nil
        }
    }

    private static func ordered(_ envelopes: [Data]) throws -> [WalletBackupEnvelope] {
        let parsed = envelopes.compactMap { WalletBackupEnvelope([UInt8]($0)) }
        let wrappers = parsed.compactMap(\.wrapper)
        guard envelopes.count == WalletBackupCrypto.shareCount, parsed.count == envelopes.count,
              wrappers.isEmpty || wrappers.count == parsed.count,
              wrappers.allSatisfy({ $0.count == WalletBackupCrypto.shareCount && $0.set == wrappers[0].set }) else {
            throw WalletBackupCryptoError.invalidInput
        }
        guard !wrappers.isEmpty else { return parsed }
        return try (0..<UInt32(WalletBackupCrypto.shareCount)).map { index in
            guard let envelope = parsed.first(where: { $0.wrapper?.index == index }) else { throw WalletBackupCryptoError.invalidInput }
            return envelope
        }
    }
}
