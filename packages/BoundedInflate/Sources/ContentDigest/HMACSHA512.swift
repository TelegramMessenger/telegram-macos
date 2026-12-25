public enum HMACSHA512 {
    private static let blockLength = 128

    public static func authenticate(_ bytes: [UInt8], key: [UInt8]) -> [UInt8] {
        let key = key.count > blockLength ? SHA512Digest.hash(key) : key
        let block = key + [UInt8](repeating: 0, count: blockLength - key.count)
        return SHA512Digest.hash(block.map { $0 ^ 0x5c } + SHA512Digest.hash(block.map { $0 ^ 0x36 } + bytes))
    }
}
