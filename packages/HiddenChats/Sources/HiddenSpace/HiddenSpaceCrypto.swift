import ContentDigest
import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif

final class HMACSHA256 {
    static let length = SHA256Digest.byteCount

    private static let blockLength = 64

    private var inner = SHA256Digest()
    private var outer = SHA256Digest()

    init(key: [UInt8]) {
        var block = key.count > HMACSHA256.blockLength ? SHA256Digest.hash(key) : key
        block.append(contentsOf: repeatElement(0, count: HMACSHA256.blockLength - block.count))
        defer {
            SecretBytes.wipe(&block)
        }
        for index in block.indices {
            block[index] ^= 0x36
        }
        self.inner.update(block)
        for index in block.indices {
            block[index] ^= 0x36 ^ 0x5c
        }
        self.outer.update(block)
    }

    convenience init(key: SecretBytes) {
        self.init(key: key.withBytes { $0 })
    }

    deinit {
        self.inner.wipe()
        self.outer.wipe()
    }

    func update(_ bytes: [UInt8]) {
        self.inner.update(bytes)
    }

    func update(_ secret: SecretBytes) {
        secret.withBytes { self.update($0) }
    }

    func update(bigEndian value: UInt32) {
        self.inner.update(HiddenSpaceCrypto.bigEndianBytes(value))
    }

    func update(byte value: UInt8) {
        self.inner.update([value])
    }

    func finalize() -> SecretBytes {
        var bytes = [UInt8]()
        self.finalize(into: &bytes)
        return SecretBytes(taking: bytes)
    }

    func finalize(into bytes: inout [UInt8]) {
        var digest = self.inner.finalizeAndWipe()
        self.outer.update(digest)
        SecretBytes.wipe(&digest)
        bytes = self.outer.finalizeAndWipe()
    }
}

enum HiddenSpaceCrypto {
    static func bigEndianBytes(_ value: UInt32) -> [UInt8] {
        return [UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    static func appendBigEndian(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }

    static func fillRandom(_ bytes: inout [UInt8]) throws {
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices {
            bytes[index] = generator.next()
        }
    }

    static func randomBytes(count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        try fillRandom(&bytes)
        return bytes
    }

    static func randomData(count: Int) throws -> Data {
        return Data(try randomBytes(count: count))
    }

    static func randomSecret(count: Int) throws -> SecretBytes {
        let secret = SecretBytes(count: count)
        try secret.withMutableBytes { try fillRandom(&$0) }
        return secret
    }

    static func sha256(_ parts: [Data]) -> Data {
        var digest = SHA256Digest()
        for part in parts {
            digest.update(part)
        }
        return Data(digest.finalize())
    }

    private static let zeroSalt = [UInt8](repeating: 0, count: HMACSHA256.length)

    static func hkdfSHA256Bytes(inputKey: SecretBytes, salt: [UInt8], info: [UInt8], length: Int) -> [UInt8] {
        let extract = HMACSHA256(key: salt.isEmpty ? zeroSalt : salt)
        extract.update(inputKey)
        return hkdfExpand(extract, info: info, length: length)
    }

    private static func hkdfExpand(_ extract: HMACSHA256, info: [UInt8], length: Int) -> [UInt8] {
        precondition(length > 0 && length <= 255 * HMACSHA256.length)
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
        try key.withBytes { key in
            try aes256CTR(key: key, counter: counter, input: input, output: &output)
        }
    }

    static func aes256CTR(key: [UInt8], counter: [UInt8], input: [UInt8], output: inout [UInt8]) throws {
        guard key.count == AES256.keyLength, counter.count == AES256.blockLength, output.count >= input.count else {
            throw HiddenSpaceError.cipherFailed
        }
        #if canImport(CommonCrypto)
        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(
            CCOperation(kCCEncrypt),
            CCMode(kCCModeCTR),
            CCAlgorithm(kCCAlgorithmAES),
            CCPadding(ccNoPadding),
            counter,
            key,
            key.count,
            nil,
            0,
            0,
            CCModeOptions(kCCModeOptionCTR_BE),
            &cryptor
        )
        guard status == CCCryptorStatus(kCCSuccess), let cryptor = cryptor else {
            throw HiddenSpaceError.cipherFailed
        }
        defer {
            CCCryptorRelease(cryptor)
        }
        guard !input.isEmpty else {
            return
        }
        var moved = 0
        status = CCCryptorUpdate(cryptor, input, input.count, &output, output.count, &moved)
        guard status == CCCryptorStatus(kCCSuccess), moved == input.count else {
            throw HiddenSpaceError.cipherFailed
        }
        #else
        AES256(key: key).applyCounterMode(counter: counter, input: input, output: &output)
        #endif
    }

    static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        var difference: UInt8 = 0
        for index in 0 ..< lhs.count {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }
}
