public final class AES256BlockChain {
    private let cipher: AES256

    public init(key: [UInt8]) {
        cipher = AES256(key: key)
    }

    public func encrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        precondition(vector.count == AES256.blockLength && input.count % AES256.blockLength == 0)
        let empty = [UInt8](repeating: 0, count: AES256.blockLength)
        var output: [UInt8] = [], block = vector
        for start in stride(from: 0, to: input.count, by: AES256.blockLength) {
            let mixed = zip(block, input[start...]).map { $0 ^ $1 }
            cipher.applyCounterMode(counter: mixed, input: empty, output: &block)
            output += block
        }
        return output
    }

    public func decrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        precondition(vector.count == AES256.blockLength && input.count % AES256.blockLength == 0)
        let chain = vector + input
        return stride(from: 0, to: input.count, by: AES256.blockLength).flatMap { start in
            zip(decrypted(input[start ..< start + AES256.blockLength]), chain[start...]).map { $0 ^ $1 }
        }
    }

    private func decrypted(_ block: ArraySlice<UInt8>) -> [UInt8] {
        var bytes = Array(repeatElement(block, count: BitSlicedBlocks.byteCount / AES256.blockLength).joined())
        var blocks = BitSlicedBlocks(bytes: bytes)
        blocks ^= cipher.roundKeys[AES256.rounds]
        for round in (0 ..< AES256.rounds).reversed() {
            for _ in 0 ..< 3 { blocks.shiftRows() }
            blocks.invertSubstituteBytes()
            blocks ^= cipher.roundKeys[round]
            if round > 0 {
                for _ in 0 ..< 3 { blocks.mixColumns() }
            }
        }
        blocks.write(to: &bytes)
        return Array(bytes.prefix(AES256.blockLength))
    }
}
