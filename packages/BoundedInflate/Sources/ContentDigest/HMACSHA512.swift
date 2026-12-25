public enum HMACSHA512 {
    private static let blockLength = 128

    public static func authenticate(_ bytes: [UInt8], key: [UInt8]) -> [UInt8] {
        let key = key.count > blockLength ? SHA512Digest.hash(key) : key
        var innerPad = [UInt8](repeating: 0x36, count: blockLength)
        var outerPad = [UInt8](repeating: 0x5c, count: blockLength)
        for index in 0 ..< key.count {
            let byte = key[index]
            innerPad[index] = byte ^ 0x36
            outerPad[index] = byte ^ 0x5c
        }
        var inner = SHA512Digest.Hasher()
        inner.update(innerPad)
        inner.update(bytes)
        let innerDigest = inner.finalize()
        var outer = SHA512Digest.Hasher()
        outer.update(outerPad)
        outer.update(innerDigest)
        return outer.finalize()
    }
}
