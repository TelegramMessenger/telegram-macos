public struct SHA256MAC {
    public static let byteCount = SHA256Digest.byteCount

    private static let blockLength = 64

    private var inner = SHA256Digest()
    private var outer = SHA256Digest()

    public init(key: [UInt8]) {
        var block: [UInt8]
        if key.count > SHA256MAC.blockLength {
            var keyDigest = SHA256Digest()
            keyDigest.update(key)
            block = keyDigest.finalizeAndWipe()
        } else {
            block = key
        }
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

    public mutating func wipe() {
        inner.wipe()
        outer.wipe()
    }

    public func finalize() -> [UInt8] {
        var result = outer
        result.update(inner.finalize())
        return result.finalize()
    }

    public mutating func finalizeAndWipe() -> [UInt8] {
        var digest = inner.finalizeAndWipe()
        defer { digest.overwrite(with: 0) }
        outer.update(digest)
        return outer.finalizeAndWipe()
    }

    public func authenticate(_ bytes: [UInt8]) -> [UInt8] {
        var mac = self
        mac.update(bytes)
        return mac.finalize()
    }

    public static func derivedKey(password: [UInt8], salt: [UInt8], iterations: Int) -> [UInt8] {
        precondition(iterations > 0 && iterations <= Int(UInt32.max))
        var mac = SHA256MAC(key: password)
        defer { mac.wipe() }
        return SHA256Digest.stretch(mac.authenticate(salt + [0, 0, 0, 1]), inner: mac.inner, outer: mac.outer, iterations: iterations)
    }
}
