import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif

public struct SHA256Digest {
    public static let byteCount = 32
    private static let blockBytes = 64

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

    public func finalize() -> [UInt8] {
        var last = self
        return last.finish()
    }

    public mutating func finalizeAndWipe() -> [UInt8] {
        defer { wipe() }
        return finish()
    }

    #if canImport(CommonCrypto)
    private var context: CC_SHA256_CTX = { var context = CC_SHA256_CTX(); CC_SHA256_Init(&context); return context }()

    public mutating func update(_ bytes: [UInt8]) {
        if bytes.count <= Int(UInt32.max) { _ = CC_SHA256_Update(&context, bytes, CC_LONG(bytes.count)); return }
        stride(from: 0, to: bytes.count, by: Int(UInt32.max)).forEach { start in
            let end = start > bytes.count - Int(UInt32.max) ? bytes.count : start + Int(UInt32.max), chunk = Array(bytes[start..<end])
            _ = CC_SHA256_Update(&context, chunk, CC_LONG(chunk.count))
        }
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

    public mutating func wipe() {
        _ = memset_s(&context, MemoryLayout<CC_SHA256_CTX>.size, 0, MemoryLayout<CC_SHA256_CTX>.size)
        self = SHA256Digest()
    }

    private mutating func finish() -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest
    }

    static func stretch(_ first: [UInt8], inner: SHA256Digest, outer: SHA256Digest, iterations: Int) -> [UInt8] {
        precondition(first.count == byteCount)
        var block = first, derived = first, step = CC_SHA256_CTX()
        defer {
            block.overwrite(with: 0)
            _ = memset_s(&step, MemoryLayout<CC_SHA256_CTX>.size, 0, MemoryLayout<CC_SHA256_CTX>.size)
        }
        for _ in 1 ..< iterations {
            step = inner.context
            _ = CC_SHA256_Update(&step, block, CC_LONG(byteCount))
            _ = CC_SHA256_Final(&block, &step)
            step = outer.context
            _ = CC_SHA256_Update(&step, block, CC_LONG(byteCount))
            _ = CC_SHA256_Final(&block, &step)
            for index in 0 ..< byteCount { derived[index] ^= block[index] }
        }
        return derived
    }
    #else
    private typealias Constants16 = (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)
    private static let k0: Constants16 = (0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174)
    private static let k1: Constants16 = (0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967)
    private static let k2: Constants16 = (0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070)
    private static let k3: Constants16 = (0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2)

    private struct State {
        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19
    }

    private var state = State()
    private var pending: [UInt8] = []
    private var length: UInt64 = 0

    public mutating func update(_ bytes: [UInt8]) { update(bytes.span) }

    public mutating func update(_ data: Data) { update(data.span) }

    private mutating func update(_ bytes: Span<UInt8>) {
        length &+= UInt64(bytes.count); pending.reserveCapacity(Self.blockBytes)
        var offset = 0
        if !pending.isEmpty {
            let take = min(Self.blockBytes - pending.count, bytes.count)
            for index in 0..<take { pending.append(bytes[index]) }
            offset = take
            guard pending.count == Self.blockBytes else { return }
            var block = pending
            pending = []
            Self.compressBlocks(block.span, from: 0, blocks: 1, &state)
            block.overwrite(with: 0)
            block.removeAll(keepingCapacity: true)
            pending = block
        }
        let blocks = (bytes.count - offset) / Self.blockBytes
        Self.compressBlocks(bytes, from: offset, blocks: blocks, &state)
        let rest = offset + blocks * Self.blockBytes
        for index in rest..<bytes.count { pending.append(bytes[index]) }
    }

    public mutating func wipe() {
        pending.overwrite(with: 0)
        clearWords()
        self = SHA256Digest()
    }

    @inline(never)
    private mutating func clearWords() {
        (state.h0, state.h1, state.h2, state.h3) = (0, 0, 0, 0)
        (state.h4, state.h5, state.h6, state.h7) = (0, 0, 0, 0)
    }

    @inline(__always)
    private static func rotateRight(_ value: UInt32, _ count: UInt32) -> UInt32 { value &>> count | value &<< (32 &- count) }

    @inline(__always)
    private static func word(_ bytes: Span<UInt8>, _ p: Int) -> UInt32 {
        UInt32(bytes[p]) &<< 24 | UInt32(bytes[p &+ 1]) &<< 16 | UInt32(bytes[p &+ 2]) &<< 8 | UInt32(bytes[p &+ 3])
    }

    @inline(__always)
    private static func mixed(_ word: UInt32, _ early: UInt32, _ middle: UInt32, _ late: UInt32) -> UInt32 {
        let first = rotateRight(early, 7) ^ rotateRight(early, 18) ^ early &>> 3
        return word &+ first &+ middle &+ (rotateRight(late, 17) ^ rotateRight(late, 19) ^ late &>> 10)
    }

    private mutating func finish() -> [UInt8] {
        let used = pending.count
        let total = used < 56 ? Self.blockBytes : Self.blockBytes * 2
        var tail = [UInt8](repeating: 0, count: total)
        for index in 0..<used { tail[index] = pending[index] }
        tail[used] = 0x80
        var bitLength = length &* 8
        for index in 0..<8 {
            tail[total &- 1 &- index] = UInt8(truncatingIfNeeded: bitLength)
            bitLength &>>= 8
        }
        Self.compressBlocks(tail.span, from: 0, blocks: total / Self.blockBytes, &state)
        tail.overwrite(with: 0)
        var digest = [UInt8](repeating: 0, count: Self.byteCount)
        Self.store(state, into: &digest)
        return digest
    }

    static func stretch(_ first: [UInt8], inner: SHA256Digest, outer: SHA256Digest, iterations: Int) -> [UInt8] {
        precondition(inner.length == blockBytes && outer.length == blockBytes && first.count == byteCount)
        var block = first + [0x80] + [UInt8](repeating: 0, count: blockBytes - byteCount - 1)
        block[blockBytes - 2] = UInt8((blockBytes + byteCount) * 8 / 256)
        var derived = first
        defer { block.overwrite(with: 0) }
        for _ in 1..<iterations {
            var state = inner.state
            compressBlocks(block.span, from: 0, blocks: 1, &state)
            store(state, into: &block)
            state = outer.state
            compressBlocks(block.span, from: 0, blocks: 1, &state)
            store(state, into: &block)
            for index in 0..<byteCount { derived[index] ^= block[index] }
        }
        return derived
    }

    @inline(__always)
    private static func store(_ state: State, into bytes: inout [UInt8]) {
        store(state.h0, at: 0, into: &bytes); store(state.h1, at: 4, into: &bytes)
        store(state.h2, at: 8, into: &bytes); store(state.h3, at: 12, into: &bytes)
        store(state.h4, at: 16, into: &bytes); store(state.h5, at: 20, into: &bytes)
        store(state.h6, at: 24, into: &bytes); store(state.h7, at: 28, into: &bytes)
    }

    @inline(__always)
    private static func store(_ word: UInt32, at place: Int, into bytes: inout [UInt8]) {
        bytes[place] = UInt8(truncatingIfNeeded: word >> 24)
        bytes[place &+ 1] = UInt8(truncatingIfNeeded: word >> 16)
        bytes[place &+ 2] = UInt8(truncatingIfNeeded: word >> 8)
        bytes[place &+ 3] = UInt8(truncatingIfNeeded: word)
    }

    @inline(__always)
    private static func round(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: inout UInt32, _ e: UInt32, _ f: UInt32, _ g: UInt32, _ h: inout UInt32, _ word: UInt32) {
        let first = h &+ (rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)) &+ ((f ^ g) & e ^ g) &+ word
        d = d &+ first
        h = first &+ (rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)) &+ (a & b | c & (a | b))
    }

    @inline(__always)
    private static func expand16(_ w: inout Constants16) {
        w.0 = mixed(w.0, w.1, w.9, w.14); w.1 = mixed(w.1, w.2, w.10, w.15)
        w.2 = mixed(w.2, w.3, w.11, w.0); w.3 = mixed(w.3, w.4, w.12, w.1)
        w.4 = mixed(w.4, w.5, w.13, w.2); w.5 = mixed(w.5, w.6, w.14, w.3)
        w.6 = mixed(w.6, w.7, w.15, w.4); w.7 = mixed(w.7, w.8, w.0, w.5)
        w.8 = mixed(w.8, w.9, w.1, w.6); w.9 = mixed(w.9, w.10, w.2, w.7)
        w.10 = mixed(w.10, w.11, w.3, w.8); w.11 = mixed(w.11, w.12, w.4, w.9)
        w.12 = mixed(w.12, w.13, w.5, w.10); w.13 = mixed(w.13, w.14, w.6, w.11)
        w.14 = mixed(w.14, w.15, w.7, w.12); w.15 = mixed(w.15, w.0, w.8, w.13)
    }

    @inline(__always)
    private static func rounds16(_ a: inout UInt32, _ b: inout UInt32, _ c: inout UInt32, _ d: inout UInt32, _ e: inout UInt32, _ f: inout UInt32, _ g: inout UInt32, _ h: inout UInt32, _ w: Constants16, _ k: Constants16) {
        round(a, b, c, &d, e, f, g, &h, w.0 &+ k.0); round(h, a, b, &c, d, e, f, &g, w.1 &+ k.1)
        round(g, h, a, &b, c, d, e, &f, w.2 &+ k.2); round(f, g, h, &a, b, c, d, &e, w.3 &+ k.3)
        round(e, f, g, &h, a, b, c, &d, w.4 &+ k.4); round(d, e, f, &g, h, a, b, &c, w.5 &+ k.5)
        round(c, d, e, &f, g, h, a, &b, w.6 &+ k.6); round(b, c, d, &e, f, g, h, &a, w.7 &+ k.7)
        round(a, b, c, &d, e, f, g, &h, w.8 &+ k.8); round(h, a, b, &c, d, e, f, &g, w.9 &+ k.9)
        round(g, h, a, &b, c, d, e, &f, w.10 &+ k.10); round(f, g, h, &a, b, c, d, &e, w.11 &+ k.11)
        round(e, f, g, &h, a, b, c, &d, w.12 &+ k.12); round(d, e, f, &g, h, a, b, &c, w.13 &+ k.13)
        round(c, d, e, &f, g, h, a, &b, w.14 &+ k.14); round(b, c, d, &e, f, g, h, &a, w.15 &+ k.15)
    }

    private static func compressBlocks(_ bytes: Span<UInt8>, from start: Int, blocks: Int, _ state: inout State) {
        guard blocks > 0 else { return }
        var a = state.h0, b = state.h1, c = state.h2, d = state.h3, e = state.h4, f = state.h5, g = state.h6, h = state.h7
        var offset = start
        for _ in 0..<blocks {
            let before = (a, b, c, d, e, f, g, h)
            var w: Constants16 = (
                Self.word(bytes, offset &+ 0), Self.word(bytes, offset &+ 4), Self.word(bytes, offset &+ 8), Self.word(bytes, offset &+ 12),
                Self.word(bytes, offset &+ 16), Self.word(bytes, offset &+ 20), Self.word(bytes, offset &+ 24), Self.word(bytes, offset &+ 28),
                Self.word(bytes, offset &+ 32), Self.word(bytes, offset &+ 36), Self.word(bytes, offset &+ 40), Self.word(bytes, offset &+ 44),
                Self.word(bytes, offset &+ 48), Self.word(bytes, offset &+ 52), Self.word(bytes, offset &+ 56), Self.word(bytes, offset &+ 60)
            )
            rounds16(&a, &b, &c, &d, &e, &f, &g, &h, w, Self.k0)
            expand16(&w); rounds16(&a, &b, &c, &d, &e, &f, &g, &h, w, Self.k1)
            expand16(&w); rounds16(&a, &b, &c, &d, &e, &f, &g, &h, w, Self.k2)
            expand16(&w); rounds16(&a, &b, &c, &d, &e, &f, &g, &h, w, Self.k3)
            (a, b, c, d) = (a &+ before.0, b &+ before.1, c &+ before.2, d &+ before.3)
            (e, f, g, h) = (e &+ before.4, f &+ before.5, g &+ before.6, h &+ before.7)
            offset &+= Self.blockBytes
        }
        (state.h0, state.h1, state.h2, state.h3) = (a, b, c, d)
        (state.h4, state.h5, state.h6, state.h7) = (e, f, g, h)
    }
    #endif
}
