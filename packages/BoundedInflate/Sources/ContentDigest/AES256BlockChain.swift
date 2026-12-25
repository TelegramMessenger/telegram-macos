public final class AES256BlockChain {
    private let cipher: AES256

    public init(key: [UInt8]) {
        cipher = AES256(key: key)
    }

    public func encrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        precondition(vector.count == AES256.blockLength && input.count % AES256.blockLength == 0)
        guard !input.isEmpty else { return [] }
        var singleKeys = cipher.roundKeys.map(\.lane0)
        defer {
            AES256.wipe(&singleKeys)
        }
        var output = [UInt8](repeating: 0, count: input.count)
        var prev0 = AES256.word(vector, at: 0)
        var prev1 = AES256.word(vector, at: 8)
        for start in stride(from: 0, to: input.count, by: AES256.blockLength) {
            var state = BitSlicedSingle(singleBlock: prev0 ^ AES256.word(input, at: start), prev1 ^ AES256.word(input, at: start + 8))
            AES256.encryptSingle(&state, roundKeys: singleKeys)
            (prev0, prev1) = state.finishSingleBlock()
            AES256.storeWord(prev0, to: &output, at: start)
            AES256.storeWord(prev1, to: &output, at: start + 8)
        }
        return output
    }

    public func decrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        precondition(vector.count == AES256.blockLength && input.count % AES256.blockLength == 0)
        guard !input.isEmpty else { return [] }
        var output = [UInt8](repeating: 0, count: input.count)
        var plain = [UInt64](repeating: 0, count: BitSlicedBlocks.wordCount)
        defer {
            AES256.wipe(&plain)
        }
        for start in stride(from: 0, to: input.count, by: BitSlicedBlocks.byteCount) {
            let chunk = min(BitSlicedBlocks.byteCount, input.count - start)
            var blocks = BitSlicedBlocks(bytes: input, offset: start, count: chunk)
            cipher.decrypt(&blocks)
            blocks.write(to: &plain)
            let words = chunk / 8
            if start == 0 {
                AES256.combine(vector, plain[0], at: 0, into: &output, outputAt: 0)
                AES256.combine(vector, plain[1], at: 8, into: &output, outputAt: 8)
                for index in 2 ..< words {
                    AES256.combine(input, plain[index], at: (index - 2) * 8, into: &output, outputAt: index * 8)
                }
            } else {
                let chainStart = start - AES256.blockLength
                for index in 0 ..< words {
                    AES256.combine(input, plain[index], at: chainStart + index * 8, into: &output, outputAt: start + index * 8)
                }
            }
        }
        return output
    }
}
