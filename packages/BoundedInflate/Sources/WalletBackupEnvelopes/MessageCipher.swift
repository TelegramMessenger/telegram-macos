import ContentDigest

struct MessageCipher {
    private static let identifierBytes = 16
    private static let minimumPrefixBytes = 16

    private let encryptionKey: WipedBytes
    private let authenticationKey: WipedBytes

    init(sharedSecret: [UInt8]) {
        let secret = WipedBytes(HMACSHA512.authenticate(sharedSecret, key: [UInt8]("tde2e_shared_secret".utf8)))
        let keys = WipedBytes(HMACSHA512.authenticate([UInt8]("tde2e_encrypt_data".utf8), key: Array(secret.bytes[..<32])))
        encryptionKey = WipedBytes(Array(keys.bytes[..<32]))
        authenticationKey = WipedBytes(Array(keys.bytes[32...]))
    }

    func encrypt(_ message: [UInt8]) -> [UInt8] {
        let filling = (AES256.blockLength - message.count % AES256.blockLength) % AES256.blockLength
        var prefix = [UInt8].random(count: Self.minimumPrefixBytes + filling)
        prefix[0] = UInt8(prefix.count)
        let padded = prefix + message
        let identifier = self.identifier(of: padded)
        let (cipher, vector) = chain(for: identifier)
        return identifier + cipher.encrypt(padded, vector: vector)
    }

    func decrypt(_ message: [UInt8]) -> [UInt8]? {
        guard message.count >= Self.identifierBytes, message.count % AES256.blockLength == 0 else { return nil }
        let identifier = Array(message.prefix(Self.identifierBytes))
        let (cipher, vector) = chain(for: identifier)
        let padded = cipher.decrypt(Array(message.dropFirst(Self.identifierBytes)), vector: vector)
        guard zip(identifier, self.identifier(of: padded)).reduce(0, { $0 | ($1.0 ^ $1.1) }) == 0,
              let prefixBytes = padded.first.map(Int.init), prefixBytes >= Self.minimumPrefixBytes, prefixBytes <= padded.count
        else { return nil }
        return Array(padded.dropFirst(prefixBytes))
    }

    private func identifier(of padded: [UInt8]) -> [UInt8] {
        Array(SHA256MAC(key: authenticationKey.bytes).authenticate(padded + [0, 0, 0, 0]).prefix(Self.identifierBytes))
    }

    private func chain(for identifier: [UInt8]) -> (cipher: AES256BlockChain, vector: [UInt8]) {
        let bytes = HMACSHA512.authenticate(identifier, key: encryptionKey.bytes)
        return (AES256BlockChain(key: Array(bytes[..<32])), Array(bytes[32..<48]))
    }
}

extension Array where Element == UInt8 {
    static func random(count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in .random(in: 0...255, using: &generator) }
    }
}
