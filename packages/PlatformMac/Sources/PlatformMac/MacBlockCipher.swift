import CommonCrypto
import Foundation
import PlatformServices

final class MacBlockCipher: PlatformBlockCipher {
    func encrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        crypt(data, key: key, vector: vector, operation: CCOperation(kCCEncrypt))
    }

    func decrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        guard !data.isEmpty, data.count % kCCBlockSizeAES128 == 0 else { return nil }
        return crypt(data, key: key, vector: vector, operation: CCOperation(kCCDecrypt))
    }

    private func crypt(_ data: Data, key: Data, vector: Data, operation: CCOperation) -> Data? {
        guard key.count == kCCKeySizeAES256, vector.count == kCCBlockSizeAES128 else { return nil }
        var output = [UInt8](repeating: 0, count: data.count + kCCBlockSizeAES128)
        var written = 0
        let status = CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), [UInt8](key), key.count, [UInt8](vector),
                             [UInt8](data), data.count, &output, output.count, &written)
        return status == kCCSuccess ? Data(output.prefix(written)) : nil
    }
}
