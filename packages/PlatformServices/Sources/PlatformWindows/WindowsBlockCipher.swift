import Foundation
import PlatformServices
#if os(Windows)
import PlatformWindowsBlockCipherNative
#endif

public protocol WindowsBlockCipherHost: AnyObject {
    func encrypt(_ data: Data, key: Data, vector: Data) -> Data?
    func decrypt(_ data: Data, key: Data, vector: Data) -> Data?
}

public final class WindowsBlockCipher: PlatformBlockCipher {
    static let keyLength = 32
    static let blockLength = 16

    private let host: WindowsBlockCipherHost

    public init(host: WindowsBlockCipherHost) {
        self.host = host
    }

    #if os(Windows)
    public convenience init() {
        self.init(host: NativeWindowsBlockCipherHost())
    }
    #endif

    public func encrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        guard key.count == Self.keyLength,
              vector.count == Self.blockLength,
              UInt64(data.count) <= UInt64(UInt32.max - 16) else {
            return nil
        }
        return host.encrypt(data, key: key, vector: vector)
    }

    public func decrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        guard key.count == Self.keyLength,
              vector.count == Self.blockLength,
              !data.isEmpty,
              data.count % Self.blockLength == 0,
              UInt64(data.count) <= UInt64(UInt32.max) else {
            return nil
        }
        return host.decrypt(data, key: key, vector: vector)
    }
}

#if os(Windows)
private final class NativeWindowsBlockCipherHost: WindowsBlockCipherHost {
    func encrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        let inputBytes = [UInt8](data)
        let keyBytes = [UInt8](key)
        let ivBytes = [UInt8](vector)
        var output = [UInt8](repeating: 0, count: data.count + WindowsBlockCipher.blockLength)
        var written = 0
        let status = platform_windows_block_cipher_encrypt(
            inputBytes,
            inputBytes.count,
            keyBytes,
            keyBytes.count,
            ivBytes,
            ivBytes.count,
            &output,
            output.count,
            &written
        )
        guard status != 0, written <= output.count else { return nil }
        return Data(output.prefix(written))
    }

    func decrypt(_ data: Data, key: Data, vector: Data) -> Data? {
        let inputBytes = [UInt8](data)
        let keyBytes = [UInt8](key)
        let ivBytes = [UInt8](vector)
        var output = [UInt8](repeating: 0, count: data.count)
        var written = 0
        let status = platform_windows_block_cipher_decrypt(
            inputBytes,
            inputBytes.count,
            keyBytes,
            keyBytes.count,
            ivBytes,
            ivBytes.count,
            &output,
            output.count,
            &written
        )
        guard status != 0, written <= output.count else { return nil }
        return Data(output.prefix(written))
    }
}
#endif
