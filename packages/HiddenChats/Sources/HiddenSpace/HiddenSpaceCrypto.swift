import ContentDigest
import Foundation

enum HiddenSpaceCrypto {
    static func bigEndianBytes(_ value: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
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

    private static let zeroSalt = [UInt8](repeating: 0, count: SHA256MAC.byteCount)

    static func hkdfSHA256Bytes(inputKey: SecretBytes, salt: [UInt8], info: [UInt8], length: Int) -> [UInt8] {
        precondition(length > 0 && length <= 255 * SHA256MAC.byteCount)
        var extract = SHA256MAC(key: salt.isEmpty ? zeroSalt : salt)
        inputKey.withBytes { extract.update($0) }
        var pseudorandomKey = extract.finalizeAndWipe()
        defer { SecretBytes.wipe(&pseudorandomKey) }
        var output = [UInt8]()
        output.reserveCapacity(length)
        var block = [UInt8]()
        defer { SecretBytes.wipe(&block) }
        var counter: UInt8 = 1
        while output.count < length {
            var mac = SHA256MAC(key: pseudorandomKey)
            mac.update(block)
            mac.update(info)
            mac.update([counter])
            let next = mac.finalizeAndWipe()
            SecretBytes.wipe(&block)
            block = next
            output.append(contentsOf: block[0 ..< Swift.min(SHA256MAC.byteCount, length - output.count)])
            counter &+= 1
        }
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
        var mac = key.withBytes(SHA256MAC.init)
        mac.update(header)
        mac.update(nonce)
        mac.update(ciphertext)
        return mac.finalizeAndWipe()
    }

    static func seal(plaintext: [UInt8], keys: HiddenSpaceSlotKeys, tagHeader: [UInt8]) throws -> Data {
        let nonce = try randomBytes(count: HiddenSpaceHeader.nonceSize)
        var ciphertext = [UInt8](repeating: 0, count: plaintext.count)
        if !plaintext.isEmpty {
            try aes256CTR(key: keys.encryption, counter: nonce, input: plaintext, output: &ciphertext)
        }
        var sealed = Data(capacity: nonce.count + ciphertext.count + SHA256MAC.byteCount)
        sealed.append(contentsOf: nonce)
        sealed.append(contentsOf: ciphertext)
        sealed.append(contentsOf: authenticate(key: keys.authentication, header: tagHeader, nonce: nonce, ciphertext: ciphertext))
        return sealed
    }

    static func open(_ sealed: Data, keys: HiddenSpaceSlotKeys, alwaysDecrypt: Bool = false, tagHeader: (Int) -> [UInt8]) -> [UInt8]? {
        let overhead = HiddenSpaceHeader.nonceSize + SHA256MAC.byteCount
        guard sealed.count >= overhead else { return nil }
        let start = sealed.startIndex, end = sealed.endIndex
        let nonce = [UInt8](sealed[start ..< start + HiddenSpaceHeader.nonceSize])
        let ciphertext = [UInt8](sealed[start + HiddenSpaceHeader.nonceSize ..< end - SHA256MAC.byteCount])
        let storedTag = [UInt8](sealed[end - SHA256MAC.byteCount ..< end])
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
