public final class AES256BlockChain: SecretHolder {
    private static let rounds = 14

    private let encryption: AES256
    private var roundKeys: [SIMD8<UInt64>]

    public init(key: [UInt8]) {
        encryption = AES256(key: key)
        var schedule = key, roundConstant: UInt8 = 1
        for round in 2 ... Self.rounds {
            var substituted = BitSlicedBlocks(repeating: schedule.suffix(AES256.blockLength))
            substituted.substituteBytes()
            var last = substituted.firstBlock.suffix(4)
            if round % 2 == 0 {
                last.append(last.removeFirst())
                last[last.startIndex] ^= roundConstant
                roundConstant <<= 1
            }
            schedule += zip(schedule.suffix(AES256.keyLength), last).map { $0 ^ $1 }
            for _ in 4 ..< AES256.blockLength {
                schedule.append(schedule[schedule.count - AES256.keyLength] ^ schedule[schedule.count - 4])
            }
        }
        roundKeys = (0 ... Self.rounds).map { BitSlicedBlocks(repeating: schedule[$0 * AES256.blockLength ..< ($0 + 1) * AES256.blockLength]).planes }
        schedule.overwrite(with: 0)
    }

    deinit {
        roundKeys.overwrite(with: SIMD8())
    }

    public func encrypt(_ input: [UInt8], vector: [UInt8]) -> [UInt8] {
        precondition(vector.count == AES256.blockLength && input.count % AES256.blockLength == 0)
        let empty = [UInt8](repeating: 0, count: AES256.blockLength)
        var output: [UInt8] = [], block = vector
        for start in stride(from: 0, to: input.count, by: AES256.blockLength) {
            let mixed = zip(block, input[start...]).map { $0 ^ $1 }
            encryption.applyCounterMode(counter: mixed, input: empty, output: &block)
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
        var blocks = BitSlicedBlocks(repeating: block)
        blocks.planes ^= roundKeys[Self.rounds]
        for round in (0 ..< Self.rounds).reversed() {
            (0 ..< 3).forEach { _ in blocks.shiftRows() }
            blocks.invertSubstituteBytes()
            blocks.planes ^= roundKeys[round]
            if round > 0 {
                (0 ..< 3).forEach { _ in blocks.mixColumns() }
            }
        }
        return blocks.firstBlock
    }
}

private extension BitSlicedBlocks {
    init(repeating block: ArraySlice<UInt8>) {
        self.init(bytes: Array(repeatElement(block, count: BitSlicedBlocks.byteCount / AES256.blockLength).joined()))
    }

    var firstBlock: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount)
        write(to: &bytes)
        return Array(bytes.prefix(AES256.blockLength))
    }

    mutating func invertSubstituteBytes() {
        invertAffineMap()
        substituteBytes()
        invertAffineMap()
    }

    private mutating func invertAffineMap() {
        let lanes = planes
        for plane in 0 ..< 8 {
            planes[plane] = lanes[(plane + 2) % 8] ^ lanes[(plane + 5) % 8] ^ lanes[(plane + 7) % 8]
        }
        planes ^= SIMD8(.max, 0, .max, 0, 0, 0, 0, 0)
    }
}
