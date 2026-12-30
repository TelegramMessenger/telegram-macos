public final class AES256BlockChain {
    private let cipher: AES256

    public init(key: [UInt8]) {
        cipher = AES256(key: key)
    }

    public func encrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        cipher.transform(.encryptChain, vector: vector, input: input[...])
    }

    public func decrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        cipher.transform(.decryptChain, vector: vector, input: input[...])
    }
}
