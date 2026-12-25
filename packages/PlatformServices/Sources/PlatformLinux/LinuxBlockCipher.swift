import ContentDigest
import Foundation
import PlatformServices

public final class LinuxBlockCipher: PlatformBlockCipher {
    public init() {}

    public func encrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        let block = AES256.blockLength
        guard key.count == AES256.keyLength, vector.count == block else { return nil }
        let pad = block - (data.count % block)
        guard data.count <= Int.max - pad else { return nil }
        let keyBytes = WipedBytes([UInt8](key))
        let ivBytes = WipedBytes([UInt8](vector))
        var raw = [UInt8]()
        raw.reserveCapacity(data.count + pad)
        raw.append(contentsOf: data)
        raw.append(contentsOf: repeatElement(UInt8(pad), count: pad))
        let padded = WipedBytes(raw)
        return Data(AES256BlockChain(key: keyBytes.bytes).encrypt(padded.bytes, vector: ivBytes.bytes))
    }

    public func decrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        let block = AES256.blockLength
        guard key.count == AES256.keyLength, vector.count == block, !data.isEmpty, data.count % block == 0 else { return nil }
        let keyBytes = WipedBytes([UInt8](key))
        let ivBytes = WipedBytes([UInt8](vector))
        let plaintext = WipedBytes(AES256BlockChain(key: keyBytes.bytes).decrypt([UInt8](data), vector: ivBytes.bytes))
        let bytes = plaintext.bytes
        let last = bytes[bytes.count - 1]
        let pad = Int(last)
        let invalid = ((pad &- 1) >> (Int.bitWidth - 1)) | ((block &- pad) >> (Int.bitWidth - 1))
        var diff: UInt8 = 0
        for offset in 0 ..< block {
            let mask = UInt8(truncatingIfNeeded: (offset &- pad) >> (Int.bitWidth - 1))
            diff |= (bytes[bytes.count - 1 - offset] ^ last) & mask
        }
        guard invalid == 0, diff == 0 else { return nil }
        return Data(bytes.prefix(bytes.count - pad))
    }
}
