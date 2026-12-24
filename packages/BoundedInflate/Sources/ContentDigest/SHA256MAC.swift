public struct SHA256MAC: SecretHolder {
    private static let blockLength = 64

    private var inner = SHA256Digest()
    private var outer = SHA256Digest()

    public init(key: [UInt8]) {
        var block = key.count > SHA256MAC.blockLength ? SHA256Digest.hash(key) : key
        block.append(contentsOf: repeatElement(0, count: SHA256MAC.blockLength - block.count))
        for index in block.indices {
            block[index] ^= 0x36
        }
        inner.update(block)
        for index in block.indices {
            block[index] ^= 0x36 ^ 0x5c
        }
        outer.update(block)
        block.overwrite(with: 0)
    }

    public mutating func update(_ bytes: [UInt8]) {
        inner.update(bytes)
    }

    public func finalize() -> [UInt8] {
        var result = outer
        result.update(inner.finalize())
        return result.finalize()
    }

    public func authenticate(_ bytes: [UInt8]) -> [UInt8] {
        var mac = self
        mac.update(bytes)
        return mac.finalize()
    }
}
