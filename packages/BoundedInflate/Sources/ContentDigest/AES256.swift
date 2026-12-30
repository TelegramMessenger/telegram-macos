#if canImport(CommonCrypto)
import CommonCrypto
#endif

public final class AES256 {
    public static let keyLength = 32
    public static let blockLength = 16

    private let key: WipedBytes

    public init(key: [UInt8]) {
        precondition(key.count == AES256.keyLength)
        self.key = WipedBytes(key)
    }

    public static func applyCounterMode(key: [UInt8], counter: [UInt8], input: [UInt8], count: Int, output: inout [UInt8]) -> Bool {
        guard key.count == keyLength, counter.count == blockLength, count >= 0, count <= input.count, count <= output.count else {
            return false
        }
        #if canImport(CommonCrypto)
        var cryptor: CCCryptorRef?
        let created = CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), counter, key, key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        guard created == CCCryptorStatus(kCCSuccess), let cryptor = cryptor else {
            return false
        }
        defer {
            CCCryptorRelease(cryptor)
        }
        guard count > 0 else {
            return true
        }
        var moved = 0
        let updated = CCCryptorUpdate(cryptor, input, count, &output, output.count, &moved)
        return updated == CCCryptorStatus(kCCSuccess) && moved == count
        #else
        AES256(key: key).applyCounterMode(counter: counter, input: input[..<count], output: &output)
        return true
        #endif
    }

    public func applyCounterMode(counter: [UInt8], input: [UInt8], output: inout [UInt8]) {
        applyCounterMode(counter: counter, input: input[...], output: &output)
    }

    private func applyCounterMode(counter: [UInt8], input: ArraySlice<UInt8>, output: inout [UInt8]) {
        precondition(output.count >= input.count)
        let changed = transform(.counterMode, vector: counter, input: input)
        if output.count == changed.count { output = changed } else { output.replaceSubrange(..<changed.count, with: changed) }
    }

    func transform(_ step: DigestStep, vector: [UInt8], input: ArraySlice<UInt8>) -> [UInt8] {
        guard let output = step.answer([key.bytes[...], vector[...], input], count: input.count) else {
            preconditionFailure("AES-256 takes a vector of 16 bytes and whole blocks")
        }
        return output
    }
}
