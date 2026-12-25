import ContentDigest
import Foundation

extension NSLock {
    @discardableResult
    func sync<R>(_ body: () throws -> R) rethrows -> R {
        lock()
        defer { unlock() }
        return try body()
    }
}

final class HMACSHA256 {
    static let length = SHA256Digest.byteCount

    private static let blockLength = 64

    private var inner = SHA256Digest()
    private var outer = SHA256Digest()

    init(key: [UInt8]) {
        var block: [UInt8]
        if key.count > HMACSHA256.blockLength {
            var keyDigest = SHA256Digest()
            keyDigest.update(key)
            block = keyDigest.finalizeAndWipe()
        } else {
            block = key
        }
        block.append(contentsOf: repeatElement(0, count: HMACSHA256.blockLength - block.count))
        defer { SecretBytes.wipe(&block) }
        for index in block.indices { block[index] ^= 0x36 }
        self.inner.update(block)
        for index in block.indices { block[index] ^= 0x36 ^ 0x5c }
        self.outer.update(block)
    }

    convenience init(key: SecretBytes) { self.init(key: key.withBytes { $0 }) }

    deinit {
        self.inner.wipe()
        self.outer.wipe()
    }

    func update(_ bytes: [UInt8]) { self.inner.update(bytes) }

    func update(_ secret: SecretBytes) { secret.withBytes { self.update($0) } }

    func update(bigEndian value: UInt32) { self.inner.update(HiddenSpaceCrypto.bigEndianBytes(value)) }

    func update(byte value: UInt8) { self.inner.update([value]) }

    func finalize() -> SecretBytes {
        var bytes = [UInt8]()
        self.finalize(into: &bytes)
        return SecretBytes(taking: bytes)
    }

    func finalize(into bytes: inout [UInt8]) {
        var digest = self.inner.finalizeAndWipe()
        self.outer.update(digest)
        SecretBytes.wipe(&digest)
        SecretBytes.wipe(&bytes)
        bytes = self.outer.finalizeAndWipe()
    }
}

enum HiddenSpaceCrypto {
    static func bigEndianBytes(_ value: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    static func appendBigEndian(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(contentsOf: bigEndianBytes(value))
    }

    static func fillRandom(_ bytes: inout [UInt8]) throws {
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices { bytes[index] = generator.next() }
    }

    static func randomBytes(count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        try fillRandom(&bytes)
        return bytes
    }

    static func randomData(count: Int) throws -> Data { Data(try randomBytes(count: count)) }

    static func randomSecret(count: Int) throws -> SecretBytes {
        let secret = SecretBytes(count: count)
        try secret.withMutableBytes { try fillRandom(&$0) }
        return secret
    }

    static func sha256(_ parts: [Data]) -> Data {
        var digest = SHA256Digest()
        for part in parts { digest.update(part) }
        return Data(digest.finalize())
    }

    private static let zeroSalt = [UInt8](repeating: 0, count: HMACSHA256.length)

    static func hkdfSHA256Bytes(inputKey: SecretBytes, salt: [UInt8], info: [UInt8], length: Int) -> [UInt8] {
        precondition(length > 0 && length <= 255 * HMACSHA256.length)
        let extract = HMACSHA256(key: salt.isEmpty ? zeroSalt : salt)
        extract.update(inputKey)
        var pseudorandomKey = [UInt8]()
        extract.finalize(into: &pseudorandomKey)
        var output = [UInt8]()
        output.reserveCapacity(length)
        var block = [UInt8]()
        var counter: UInt8 = 1
        while output.count < length {
            let mac = HMACSHA256(key: pseudorandomKey)
            mac.update(block)
            mac.update(info)
            mac.update(byte: counter)
            mac.finalize(into: &block)
            output.append(contentsOf: block[0 ..< Swift.min(HMACSHA256.length, length - output.count)])
            counter &+= 1
        }
        SecretBytes.wipe(&block)
        SecretBytes.wipe(&pseudorandomKey)
        return output
    }

    static func aes256CTR(key: SecretBytes, counter: [UInt8], input: [UInt8], output: inout [UInt8]) throws {
        try key.withBytes { try aes256CTR(key: $0, counter: counter, input: input, output: &output) }
    }

    static func aes256CTR(key: [UInt8], counter: [UInt8], input: [UInt8], output: inout [UInt8]) throws {
        guard AES256.applyCounterMode(key: key, counter: counter, input: input, count: input.count, output: &output) else {
            throw HiddenSpaceError.cipherFailed
        }
    }

    static func authenticate(key: SecretBytes, header: [UInt8], nonce: [UInt8], ciphertext: [UInt8]) -> [UInt8] {
        let mac = HMACSHA256(key: key)
        mac.update(header)
        mac.update(nonce)
        mac.update(ciphertext)
        var tag = [UInt8]()
        mac.finalize(into: &tag)
        return tag
    }

    static func seal(plaintext: [UInt8], keys: HiddenSpaceSlotKeys, tagHeader: [UInt8]) throws -> Data {
        let nonce = try randomBytes(count: HiddenSpaceHeader.nonceSize)
        var ciphertext = [UInt8](repeating: 0, count: plaintext.count)
        if !plaintext.isEmpty {
            try aes256CTR(key: keys.encryption, counter: nonce, input: plaintext, output: &ciphertext)
        }
        var sealed = Data(capacity: nonce.count + ciphertext.count + HMACSHA256.length)
        sealed.append(contentsOf: nonce)
        sealed.append(contentsOf: ciphertext)
        sealed.append(contentsOf: authenticate(key: keys.authentication, header: tagHeader, nonce: nonce, ciphertext: ciphertext))
        return sealed
    }

    static func open(_ sealed: Data, keys: HiddenSpaceSlotKeys, alwaysDecrypt: Bool = false, tagHeader: (Int) -> [UInt8]) -> [UInt8]? {
        let overhead = HiddenSpaceHeader.nonceSize + HMACSHA256.length
        guard sealed.count >= overhead else { return nil }
        let start = sealed.startIndex, end = sealed.endIndex
        let nonce = [UInt8](sealed[start ..< start + HiddenSpaceHeader.nonceSize])
        let ciphertext = [UInt8](sealed[start + HiddenSpaceHeader.nonceSize ..< end - HMACSHA256.length])
        let storedTag = [UInt8](sealed[end - HMACSHA256.length ..< end])
        let authentic = constantTimeEqual(authenticate(key: keys.authentication, header: tagHeader(ciphertext.count), nonce: nonce, ciphertext: ciphertext), storedTag)
        if !alwaysDecrypt && !authentic { return nil }
        var plaintext = [UInt8](repeating: 0, count: ciphertext.count)
        let decrypted = ciphertext.isEmpty || (try? aes256CTR(key: keys.encryption, counter: nonce, input: ciphertext, output: &plaintext)) != nil
        guard authentic, decrypted else {
            SecretBytes.wipe(&plaintext)
            return nil
        }
        return plaintext
    }

    static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in 0 ..< lhs.count { difference |= lhs[index] ^ rhs[index] }
        return difference == 0
    }
}
