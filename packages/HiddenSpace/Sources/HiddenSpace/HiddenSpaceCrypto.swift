import Foundation
import CommonCrypto
import Security

final class HMACSHA256 {
    static let length = Int(CC_SHA256_DIGEST_LENGTH)

    private var context = CCHmacContext()

    init(key: UnsafeRawBufferPointer) {
        CCHmacInit(&self.context, CCHmacAlgorithm(kCCHmacAlgSHA256), key.baseAddress, key.count)
    }

    deinit {
        withUnsafeMutableBytes(of: &self.context) { SecretBytes.wipe($0) }
    }

    func update(_ bytes: UnsafeRawBufferPointer) {
        if let base = bytes.baseAddress, bytes.count > 0 {
            CCHmacUpdate(&self.context, base, bytes.count)
        }
    }

    func update(_ data: Data) {
        data.withUnsafeBytes { self.update($0) }
    }

    func update(_ secret: SecretBytes) {
        secret.withUnsafeBytes { self.update($0) }
    }

    func update(bigEndian value: UInt32) {
        withUnsafeBytes(of: value.bigEndian) { self.update($0) }
    }

    func finalize() -> SecretBytes {
        let output = SecretBytes(count: HMACSHA256.length)
        output.withUnsafeMutableBytes { bytes in
            CCHmacFinal(&self.context, bytes.baseAddress)
        }
        return output
    }
}

enum HiddenSpaceCrypto {
    static func fillRandom(_ buffer: UnsafeMutableRawBufferPointer) throws {
        guard let base = buffer.baseAddress, buffer.count > 0 else {
            return
        }
        guard SecRandomCopyBytes(kSecRandomDefault, buffer.count, base) == errSecSuccess else {
            throw HiddenSpaceError.randomUnavailable
        }
    }

    static func randomData(count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { try fillRandom($0) }
        return data
    }

    static func randomSecret(count: Int) throws -> SecretBytes {
        let secret = SecretBytes(count: count)
        try secret.withUnsafeMutableBytes { try fillRandom($0) }
        return secret
    }

    static func sha256(_ parts: [Data]) -> Data {
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        for part in parts {
            part.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress, bytes.count > 0 {
                    _ = CC_SHA256_Update(&context, base, CC_LONG(bytes.count))
                }
            }
        }
        var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        digest.withUnsafeMutableBytes { bytes in
            _ = CC_SHA256_Final(bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), &context)
        }
        return digest
    }

    static func hkdfSHA256(inputKey: UnsafeRawBufferPointer, salt: UnsafeRawBufferPointer, info: UnsafeRawBufferPointer, length: Int) -> SecretBytes {
        precondition(length > 0 && length <= 255 * HMACSHA256.length)
        let pseudorandomKey: SecretBytes
        if salt.count > 0 {
            let mac = HMACSHA256(key: salt)
            mac.update(inputKey)
            pseudorandomKey = mac.finalize()
        } else {
            let zeroSalt = SecretBytes(count: HMACSHA256.length)
            pseudorandomKey = zeroSalt.withUnsafeBytes { zero in
                let mac = HMACSHA256(key: zero)
                mac.update(inputKey)
                return mac.finalize()
            }
        }
        let output = SecretBytes(count: length)
        var previous: SecretBytes?
        var offset = 0
        var counter: UInt8 = 1
        while offset < length {
            let block: SecretBytes = pseudorandomKey.withUnsafeBytes { key in
                let mac = HMACSHA256(key: key)
                if let previous = previous {
                    mac.update(previous)
                }
                mac.update(info)
                withUnsafeBytes(of: counter) { mac.update($0) }
                return mac.finalize()
            }
            let take = Swift.min(HMACSHA256.length, length - offset)
            output.withUnsafeMutableBytes { destination in
                block.withUnsafeBytes { source in
                    (destination.baseAddress! + offset).copyMemory(from: source.baseAddress!, byteCount: take)
                }
            }
            offset += take
            counter &+= 1
            previous = block
        }
        return output
    }

    static func hkdfSHA256(inputKey: SecretBytes, salt: Data, info: Data, length: Int) -> SecretBytes {
        return inputKey.withUnsafeBytes { key in
            salt.withUnsafeBytes { salt in
                info.withUnsafeBytes { info in
                    hkdfSHA256(inputKey: key, salt: salt, info: info, length: length)
                }
            }
        }
    }

    static func aes256CTR(key: UnsafeRawBufferPointer, counter: UnsafeRawBufferPointer, input: UnsafeRawBufferPointer, output: UnsafeMutableRawBufferPointer) throws {
        precondition(key.count == kCCKeySizeAES256)
        precondition(counter.count == kCCBlockSizeAES128)
        precondition(output.count >= input.count)
        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(
            CCOperation(kCCEncrypt),
            CCMode(kCCModeCTR),
            CCAlgorithm(kCCAlgorithmAES),
            CCPadding(ccNoPadding),
            counter.baseAddress,
            key.baseAddress,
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
        guard input.count > 0 else {
            return
        }
        var moved = 0
        status = CCCryptorUpdate(cryptor, input.baseAddress, input.count, output.baseAddress, output.count, &moved)
        guard status == CCCryptorStatus(kCCSuccess), moved == input.count else {
            throw HiddenSpaceError.cipherFailed
        }
    }

    static func constantTimeEqual(_ lhs: UnsafeRawBufferPointer, _ rhs: UnsafeRawBufferPointer) -> Bool {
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
