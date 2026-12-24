enum Blake2b {
    static let maximumLength = 64

    private static let blockLength = 128
    private static let start: [UInt64] = [
        0x6a09_e667_f3bc_c908, 0xbb67_ae85_84ca_a73b, 0x3c6e_f372_fe94_f82b, 0xa54f_f53a_5f1d_36f1,
        0x510e_527f_ade6_82d1, 0x9b05_688c_2b3e_6c1f, 0x1f83_d9ab_fb41_bd6b, 0x5be0_cd19_137e_2179,
    ]
    private static let wordOrder: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
    ]

    static func hash(_ parts: [[UInt8]], length: Int) -> [UInt8] {
        precondition(1 ... maximumLength ~= length)
        var state = start, block = [UInt8](repeating: 0, count: blockLength), filled = 0, total = 0
        defer { wipeMemory(&state); wipeMemory(&block) }
        state[0] ^= 0x0101_0000 ^ UInt64(length)
        for part in parts {
            for byte in part {
                if filled == blockLength {
                    compress(&state, block, total: total, isLast: false)
                    filled = 0
                }
                block[filled] = byte
                filled += 1
                total += 1
            }
        }
        for index in filled ..< blockLength { block[index] = 0 }
        compress(&state, block, total: total, isLast: true)
        return (0 ..< length).map { UInt8(truncatingIfNeeded: state[$0 / 8] >> UInt64($0 % 8 * 8)) }
    }

    private static func compress(_ state: inout [UInt64], _ block: [UInt8], total: Int, isLast: Bool) {
        var message = [UInt64](repeating: 0, count: 16), work = state + start
        defer { wipeMemory(&message); wipeMemory(&work) }
        for index in block.indices { message[index / 8] |= UInt64(block[index]) << UInt64(index % 8 * 8) }
        work[12] ^= UInt64(total)
        if isLast { work[14] = ~work[14] }
        for order in wordOrder {
            for column in 0 ..< 4 {
                mix(&work, column, column + 4, column + 8, column + 12, message[order[column * 2]], message[order[column * 2 + 1]])
            }
            for column in 0 ..< 4 {
                mix(&work, column, (column + 1) % 4 + 4, (column + 2) % 4 + 8, (column + 3) % 4 + 12, message[order[column * 2 + 8]], message[order[column * 2 + 9]])
            }
        }
        for index in state.indices { state[index] ^= work[index] ^ work[index + 8] }
    }

    private static func mix(_ work: inout [UInt64], _ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
        work[a] = work[a] &+ work[b] &+ x
        work[d] = rotated(work[d] ^ work[a], by: 32)
        work[c] = work[c] &+ work[d]
        work[b] = rotated(work[b] ^ work[c], by: 24)
        work[a] = work[a] &+ work[b] &+ y
        work[d] = rotated(work[d] ^ work[a], by: 16)
        work[c] = work[c] &+ work[d]
        work[b] = rotated(work[b] ^ work[c], by: 63)
    }

    private static func rotated(_ value: UInt64, by bits: UInt64) -> UInt64 { value &>> bits | value &<< (64 - bits) }
}
