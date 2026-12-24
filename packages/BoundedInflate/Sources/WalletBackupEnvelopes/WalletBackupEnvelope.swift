import ContentDigest
import Foundation

struct WalletBackupEnvelope {
    struct Wrapper {
        static let signature: UInt32 = 0x1ea87158
        static let byteCount = 16

        let index: UInt32
        let count: UInt32
        let set: UInt32
    }

    let wrapper: Wrapper?
    let publicKey: Data
    let ciphertext: [UInt8]

    init?(_ bytes: [UInt8]) {
        var content = bytes[...]
        if bytes.count >= 4, Self.word(bytes, at: 0) == Wrapper.signature {
            guard bytes.count > Wrapper.byteCount, let wrapped = Self.trailingBytes(bytes, from: Wrapper.byteCount) else { return nil }
            wrapper = Wrapper(index: Self.word(bytes, at: 4), count: Self.word(bytes, at: 8), set: Self.word(bytes, at: 12))
            content = wrapped
        } else {
            wrapper = nil
        }
        publicKey = Data(content.prefix(Ed25519.publicKeyBytes))
        ciphertext = Array(content.dropFirst(Ed25519.publicKeyBytes))
        guard !ciphertext.isEmpty, ciphertext.count % AES256.blockLength == 0 else { return nil }
    }

    static func seal(_ payload: [UInt8], for holder: Data) -> Data? {
        let key = Ed25519.SigningKey()
        return key.sharedSecret(with: holder)
            .map { key.publicKey + MessageCipher(sharedSecret: [UInt8]($0)).encrypt(payload) }
    }

    private static func word(_ bytes: [UInt8], at start: Int) -> UInt32 {
        bytes[start..<start + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func trailingBytes(_ bytes: [UInt8], from start: Int) -> ArraySlice<UInt8>? {
        let isLong = bytes[start] == 254
        guard bytes[start] != 255, !isLong || bytes.count - start >= 4 else { return nil }
        let count = isLong ? Int(word(bytes, at: start) >> 8) : Int(bytes[start])
        let first = start + (isLong ? 4 : 1), end = first + count
        guard !isLong || count >= 254, end <= bytes.count, bytes.count == (end + 3) / 4 * 4,
              bytes[end...].allSatisfy({ $0 == 0 }) else { return nil }
        return bytes[first..<end]
    }
}
