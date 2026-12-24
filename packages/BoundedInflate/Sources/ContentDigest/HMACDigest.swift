public struct HMACDigest {
    private static let blockLength = 64

    private var inner = SHA256Digest()
    private var outer = SHA256Digest()

    public init(key: [UInt8]) {
        var block = key.count > HMACDigest.blockLength ? SHA256Digest.hash(key) : key
        block.append(contentsOf: repeatElement(0, count: HMACDigest.blockLength - block.count))
        for index in block.indices {
            block[index] ^= 0x36
        }
        inner.update(block)
        for index in block.indices {
            block[index] ^= 0x36 ^ 0x5c
        }
        outer.update(block)
        for index in block.indices {
            block[index] = 0
        }
    }

    public mutating func update(_ bytes: [UInt8]) {
        inner.update(bytes)
    }

    public func finalize() -> [UInt8] {
        var result = outer
        result.update(inner.finalize())
        return result.finalize()
    }

    public static func authenticate(_ bytes: [UInt8], key: [UInt8]) -> [UInt8] {
        var mac = HMACDigest(key: key)
        mac.update(bytes)
        return mac.finalize()
    }

    public static func derivedKey(password: [UInt8], salt: [UInt8], iterations: Int) -> [UInt8] {
        precondition(iterations > 0 && iterations <= Int(UInt32.max))
        var mac = HMACDigest(key: password)
        let (inner, outer) = (mac.inner, mac.outer)
        mac.update(salt + [0, 0, 0, 1])
        return SHA256Digest.stretch(mac.finalize(), inner: inner, outer: outer, iterations: iterations)
    }
}
