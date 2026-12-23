import ContentDigest

struct ExportMAC {
    private static let blockLength = 64

    private var inner = SHA256Digest()
    private var outer = SHA256Digest()

    init(key: [UInt8]) {
        var block = key.count > ExportMAC.blockLength ? SHA256Digest.hash(key) : key
        block.append(contentsOf: repeatElement(0, count: ExportMAC.blockLength - block.count))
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

    mutating func update(_ bytes: [UInt8]) {
        inner.update(bytes)
    }

    func finalize() -> [UInt8] {
        var result = outer
        result.update(inner.finalize())
        return result.finalize()
    }

    func authenticate(_ bytes: [UInt8]) -> [UInt8] {
        var mac = self
        mac.update(bytes)
        return mac.finalize()
    }

    func stretch(salt: [UInt8], iterations: Int) -> [UInt8] {
        var block = authenticate(salt + [0, 0, 0, 1])
        var derived = block
        for _ in 1 ..< iterations {
            block = authenticate(block)
            for index in derived.indices {
                derived[index] ^= block[index]
            }
        }
        return derived
    }
}
