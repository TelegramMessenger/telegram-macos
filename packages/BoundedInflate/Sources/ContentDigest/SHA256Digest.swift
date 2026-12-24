import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif

public struct SHA256Digest {
    public static let byteCount = 32

    private static let blockBytes = 64
    private static let initialState: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    #if canImport(CommonCrypto)
    private var context: CC_SHA256_CTX = { var context = CC_SHA256_CTX(); CC_SHA256_Init(&context); return context }()
    #endif
    private var state = SHA256Digest.initialState
    private var schedule = [UInt32](repeating: 0, count: 64)
    private var pending: [UInt8] = []
    private var length: UInt64 = 0

    public init() {}

    public static func hash(_ bytes: [UInt8]) -> [UInt8] {
        var digest = SHA256Digest()
        digest.update(bytes)
        return digest.finalize()
    }

    public static func hash(_ data: Data) -> [UInt8] {
        var digest = SHA256Digest()
        digest.update(data)
        return digest.finalize()
    }

    public static func hexadecimal(_ digest: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: digest.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }

    public mutating func update(_ bytes: [UInt8]) {
        #if canImport(CommonCrypto)
        if bytes.count <= Int(UInt32.max) { _ = CC_SHA256_Update(&context, bytes, CC_LONG(bytes.count)); return }
        stride(from: 0, to: bytes.count, by: Int(UInt32.max)).forEach { start in
            let end = start > bytes.count - Int(UInt32.max) ? bytes.count : start + Int(UInt32.max), chunk = Array(bytes[start..<end])
            _ = CC_SHA256_Update(&context, chunk, CC_LONG(chunk.count))
        }
        #else
        length &+= UInt64(bytes.count); pending.reserveCapacity(Self.blockBytes)
        var offset = 0
        if !pending.isEmpty {
            offset = min(Self.blockBytes - pending.count, bytes.count)
            pending.append(contentsOf: bytes[..<offset])
            guard pending.count == Self.blockBytes else { return }
            compress(pending, from: 0, blocks: 1)
            Self.clear(&pending); pending.removeAll(keepingCapacity: true)
        }
        let blocks = (bytes.count - offset) / Self.blockBytes
        compress(bytes, from: offset, blocks: blocks)
        pending.append(contentsOf: bytes[(offset + blocks * Self.blockBytes)...])
        #endif
    }

    public mutating func update(_ data: Data) {
        let chunkBytes = 1 << 16
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: chunkBytes, limitedBy: data.endIndex) ?? data.endIndex
            update([UInt8](data[start..<end]))
            start = end
        }
    }

    public func finalize() -> [UInt8] {
        var last = self
        return last.finish()
    }

    public mutating func finalizeAndWipe() -> [UInt8] {
        defer { wipe() }
        return finish()
    }

    public mutating func wipe() {
        #if canImport(CommonCrypto)
        _ = memset_s(&context, MemoryLayout<CC_SHA256_CTX>.size, 0, MemoryLayout<CC_SHA256_CTX>.size)
        #else
        Self.clear(&state)
        Self.clear(&schedule)
        Self.clear(&pending)
        #endif
        self = SHA256Digest()
    }

    #if !canImport(CommonCrypto)
    @inline(never)
    private static func clear<Value: FixedWidthInteger>(_ values: inout [Value]) {
        for index in values.indices { values[index] = 0 }
    }
    #endif

    private mutating func finish() -> [UInt8] {
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest
        #else
        let bitLength = length &* 8
        var padding: [UInt8] = [0x80]
        let filled = (pending.count + 1 + 8) % Self.blockBytes
        padding.append(contentsOf: repeatElement(0, count: (Self.blockBytes - filled) % Self.blockBytes))
        for shift in stride(from: UInt64(56), through: 0, by: -8) {
            padding.append(UInt8(truncatingIfNeeded: bitLength >> shift))
        }
        update(padding)
        return state.flatMap { [UInt8(truncatingIfNeeded: $0 >> 24), UInt8(truncatingIfNeeded: $0 >> 16), UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] }
        #endif
    }

    private static func rotateRight(_ value: UInt32, _ count: UInt32) -> UInt32 { value &>> count | value &<< (32 &- count) }

    private mutating func compress(_ bytes: [UInt8], from start: Int, blocks: Int) {
        let constants = Self.roundConstants
        for block in 0..<blocks {
            let offset = start + block * Self.blockBytes
            for index in 0..<16 {
                let position = offset + index * 4
                schedule[index] = UInt32(bytes[position]) << 24 | UInt32(bytes[position + 1]) << 16 |
                    UInt32(bytes[position + 2]) << 8 | UInt32(bytes[position + 3])
            }
            for index in 16..<64 {
                let early = schedule[index - 15]
                let late = schedule[index - 2]
                let first = Self.rotateRight(early, 7) ^ Self.rotateRight(early, 18) ^ early >> 3
                let second = Self.rotateRight(late, 17) ^ Self.rotateRight(late, 19) ^ late >> 10
                schedule[index] = schedule[index - 16] &+ first &+ schedule[index - 7] &+ second
            }
            var a = state[0], b = state[1], c = state[2], d = state[3]
            var e = state[4], f = state[5], g = state[6], h = state[7]
            for index in 0..<64 {
                let mixedE = Self.rotateRight(e, 6) ^ Self.rotateRight(e, 11) ^ Self.rotateRight(e, 25)
                let choice = (e & f) ^ (~e & g)
                let first = h &+ mixedE &+ choice &+ constants[index] &+ schedule[index]
                let mixedA = Self.rotateRight(a, 2) ^ Self.rotateRight(a, 13) ^ Self.rotateRight(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                (h, g, f, e, d, c, b, a) = (g, f, e, d &+ first, c, b, a, first &+ mixedA &+ majority)
            }
            state[0] &+= a
            state[1] &+= b
            state[2] &+= c
            state[3] &+= d
            state[4] &+= e
            state[5] &+= f
            state[6] &+= g
            state[7] &+= h
        }
    }
}
