import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#elseif canImport(DigestRounds)
import DigestRounds
#endif

public struct SHA256Digest {
    public static let byteCount = 32
    private static let blockBytes = 64

    #if canImport(CommonCrypto)
    private var context: CC_SHA256_CTX = { var context = CC_SHA256_CTX(); CC_SHA256_Init(&context); return context }()
    #else
    struct State: Equatable {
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
    #endif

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
        update(bytes.span)
        #endif
    }

    #if !canImport(CommonCrypto)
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
            Self.clear(&block)
            block.removeAll(keepingCapacity: true)
            pending = block
        }
        let blocks = (bytes.count - offset) / Self.blockBytes
        Self.compressBlocks(bytes, from: offset, blocks: blocks, &state)
        let rest = offset + blocks * Self.blockBytes
        for index in rest..<bytes.count { pending.append(bytes[index]) }
    }
    #endif

    public mutating func update(_ data: Data) {
        #if canImport(CommonCrypto)
        let chunkBytes = 1 << 16
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: chunkBytes, limitedBy: data.endIndex) ?? data.endIndex
            update([UInt8](data[start..<end]))
            start = end
        }
        #else
        update(data.span)
        #endif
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
        Self.clear(&pending)
        clearWords()
        #endif
        self = SHA256Digest()
    }

    #if canImport(CommonCrypto)
    private mutating func finish() -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest
    }
    #else
    @inline(never)
    private static func clear<Value: FixedWidthInteger>(_ values: inout [Value]) {
        for index in values.indices { values[index] = 0 }
    }

    @inline(never)
    private mutating func clearWords() {
        state.h0 = 0
        state.h1 = 0
        state.h2 = 0
        state.h3 = 0
        state.h4 = 0
        state.h5 = 0
        state.h6 = 0
        state.h7 = 0
    }

    @inline(__always)
    private static func rotateRight(_ value: UInt32, _ count: UInt32) -> UInt32 { value &>> count | value &<< (32 &- count) }

    @inline(__always)
    private static func sigma0(_ x: UInt32) -> UInt32 { rotateRight(x, 7) ^ rotateRight(x, 18) ^ (x &>> 3) }

    @inline(__always)
    private static func sigma1(_ x: UInt32) -> UInt32 { rotateRight(x, 17) ^ rotateRight(x, 19) ^ (x &>> 10) }

    @inline(__always)
    private static func word(_ bytes: Span<UInt8>, _ p: Int) -> UInt32 {
        UInt32(bytes[p]) &<< 24 | UInt32(bytes[p &+ 1]) &<< 16 | UInt32(bytes[p &+ 2]) &<< 8 | UInt32(bytes[p &+ 3])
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
        Self.clear(&tail)
        var digest = [UInt8](repeating: 0, count: 32)
        for (index, word) in [state.h0, state.h1, state.h2, state.h3, state.h4, state.h5, state.h6, state.h7].enumerated() {
            digest[index * 4] = UInt8(truncatingIfNeeded: word >> 24)
            digest[index * 4 &+ 1] = UInt8(truncatingIfNeeded: word >> 16)
            digest[index * 4 &+ 2] = UInt8(truncatingIfNeeded: word >> 8)
            digest[index * 4 &+ 3] = UInt8(truncatingIfNeeded: word)
        }
        return digest
    }

    static func stretch(_ first: [UInt8], inner: SHA256Digest, outer: SHA256Digest, iterations: Int) -> [UInt8] {
        precondition(inner.length == blockBytes && outer.length == blockBytes && first.count == byteCount)
        var block = first + [0x80] + [UInt8](repeating: 0, count: blockBytes - byteCount - 1)
        block[blockBytes - 2] = UInt8((blockBytes + byteCount) * 8 / 256)
        var derived = first
        defer { clear(&block) }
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
    private static func round(_ a: inout UInt32, _ b: inout UInt32, _ c: inout UInt32, _ d: inout UInt32, _ e: inout UInt32, _ f: inout UInt32, _ g: inout UInt32, _ h: inout UInt32, _ w: UInt32, _ k: UInt32) {
        let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
        let ch = (e & f) ^ (~e & g)
        let t1 = h &+ s1 &+ ch &+ k &+ w
        let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
        let maj = (a & b) ^ (a & c) ^ (b & c)
        h = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ s0 &+ maj
    }

    private static func compressBlocks(_ bytes: Span<UInt8>, from start: Int, blocks: Int, _ state: inout State) {
        #if canImport(DigestRounds)
        if hasRounds {
            compressWithRounds(bytes, from: start, blocks: blocks, &state)
            return
        }
        #endif
        compressWithWords(bytes, from: start, blocks: blocks, &state)
    }

    #if canImport(DigestRounds)
    static let hasRounds = digestRoundsAreAvailable()

    @inline(__always)
    private static func words(_ bytes: Span<UInt8>, _ p: Int) -> DigestWords {
        @inline(__always)
        func word(_ p: Int) -> UInt32 {
            UInt32(bytes[p]) | UInt32(bytes[p &+ 1]) &<< 8 | UInt32(bytes[p &+ 2]) &<< 16 | UInt32(bytes[p &+ 3]) &<< 24
        }
        return DigestWords(word(p), word(p &+ 4), word(p &+ 8), word(p &+ 12))
    }

    static func compressWithRounds(_ bytes: Span<UInt8>, from start: Int, blocks: Int, _ state: inout State) {
        var mixed = digestStateFromWords(DigestWords(state.h0, state.h1, state.h2, state.h3), DigestWords(state.h4, state.h5, state.h6, state.h7))
        var offset = start
        for _ in 0..<blocks {
            mixed = digestRounds(mixed, words(bytes, offset), words(bytes, offset &+ 16), words(bytes, offset &+ 32), words(bytes, offset &+ 48))
            offset &+= blockBytes
        }
        let result = digestWordsFromState(mixed)
        state.h0 = result.first.x; state.h1 = result.first.y; state.h2 = result.first.z; state.h3 = result.first.w
        state.h4 = result.second.x; state.h5 = result.second.y; state.h6 = result.second.z; state.h7 = result.second.w
    }
    #endif

    static func compressWithWords(_ bytes: Span<UInt8>, from start: Int, blocks: Int, _ state: inout State) {
        guard blocks > 0 else { return }
        var h0 = state.h0, h1 = state.h1, h2 = state.h2, h3 = state.h3, h4 = state.h4, h5 = state.h5, h6 = state.h6, h7 = state.h7
        var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
        var offset = start
        for _ in 0..<blocks {
            var w0 = Self.word(bytes, offset &+ 0)
            var w1 = Self.word(bytes, offset &+ 4)
            var w2 = Self.word(bytes, offset &+ 8)
            var w3 = Self.word(bytes, offset &+ 12)
            var w4 = Self.word(bytes, offset &+ 16)
            var w5 = Self.word(bytes, offset &+ 20)
            var w6 = Self.word(bytes, offset &+ 24)
            var w7 = Self.word(bytes, offset &+ 28)
            var w8 = Self.word(bytes, offset &+ 32)
            var w9 = Self.word(bytes, offset &+ 36)
            var w10 = Self.word(bytes, offset &+ 40)
            var w11 = Self.word(bytes, offset &+ 44)
            var w12 = Self.word(bytes, offset &+ 48)
            var w13 = Self.word(bytes, offset &+ 52)
            var w14 = Self.word(bytes, offset &+ 56)
            var w15 = Self.word(bytes, offset &+ 60)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w0, 0x428a2f98)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w1, 0x71374491)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w2, 0xb5c0fbcf)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w3, 0xe9b5dba5)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w4, 0x3956c25b)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w5, 0x59f111f1)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w6, 0x923f82a4)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w7, 0xab1c5ed5)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w8, 0xd807aa98)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w9, 0x12835b01)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w10, 0x243185be)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w11, 0x550c7dc3)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w12, 0x72be5d74)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w13, 0x80deb1fe)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w14, 0x9bdc06a7)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w15, 0xc19bf174)
            w0 = w0 &+ Self.sigma0(w1) &+ w9 &+ Self.sigma1(w14)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w0, 0xe49b69c1)
            w1 = w1 &+ Self.sigma0(w2) &+ w10 &+ Self.sigma1(w15)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w1, 0xefbe4786)
            w2 = w2 &+ Self.sigma0(w3) &+ w11 &+ Self.sigma1(w0)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w2, 0x0fc19dc6)
            w3 = w3 &+ Self.sigma0(w4) &+ w12 &+ Self.sigma1(w1)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w3, 0x240ca1cc)
            w4 = w4 &+ Self.sigma0(w5) &+ w13 &+ Self.sigma1(w2)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w4, 0x2de92c6f)
            w5 = w5 &+ Self.sigma0(w6) &+ w14 &+ Self.sigma1(w3)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w5, 0x4a7484aa)
            w6 = w6 &+ Self.sigma0(w7) &+ w15 &+ Self.sigma1(w4)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w6, 0x5cb0a9dc)
            w7 = w7 &+ Self.sigma0(w8) &+ w0 &+ Self.sigma1(w5)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w7, 0x76f988da)
            w8 = w8 &+ Self.sigma0(w9) &+ w1 &+ Self.sigma1(w6)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w8, 0x983e5152)
            w9 = w9 &+ Self.sigma0(w10) &+ w2 &+ Self.sigma1(w7)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w9, 0xa831c66d)
            w10 = w10 &+ Self.sigma0(w11) &+ w3 &+ Self.sigma1(w8)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w10, 0xb00327c8)
            w11 = w11 &+ Self.sigma0(w12) &+ w4 &+ Self.sigma1(w9)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w11, 0xbf597fc7)
            w12 = w12 &+ Self.sigma0(w13) &+ w5 &+ Self.sigma1(w10)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w12, 0xc6e00bf3)
            w13 = w13 &+ Self.sigma0(w14) &+ w6 &+ Self.sigma1(w11)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w13, 0xd5a79147)
            w14 = w14 &+ Self.sigma0(w15) &+ w7 &+ Self.sigma1(w12)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w14, 0x06ca6351)
            w15 = w15 &+ Self.sigma0(w0) &+ w8 &+ Self.sigma1(w13)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w15, 0x14292967)
            w0 = w0 &+ Self.sigma0(w1) &+ w9 &+ Self.sigma1(w14)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w0, 0x27b70a85)
            w1 = w1 &+ Self.sigma0(w2) &+ w10 &+ Self.sigma1(w15)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w1, 0x2e1b2138)
            w2 = w2 &+ Self.sigma0(w3) &+ w11 &+ Self.sigma1(w0)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w2, 0x4d2c6dfc)
            w3 = w3 &+ Self.sigma0(w4) &+ w12 &+ Self.sigma1(w1)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w3, 0x53380d13)
            w4 = w4 &+ Self.sigma0(w5) &+ w13 &+ Self.sigma1(w2)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w4, 0x650a7354)
            w5 = w5 &+ Self.sigma0(w6) &+ w14 &+ Self.sigma1(w3)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w5, 0x766a0abb)
            w6 = w6 &+ Self.sigma0(w7) &+ w15 &+ Self.sigma1(w4)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w6, 0x81c2c92e)
            w7 = w7 &+ Self.sigma0(w8) &+ w0 &+ Self.sigma1(w5)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w7, 0x92722c85)
            w8 = w8 &+ Self.sigma0(w9) &+ w1 &+ Self.sigma1(w6)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w8, 0xa2bfe8a1)
            w9 = w9 &+ Self.sigma0(w10) &+ w2 &+ Self.sigma1(w7)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w9, 0xa81a664b)
            w10 = w10 &+ Self.sigma0(w11) &+ w3 &+ Self.sigma1(w8)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w10, 0xc24b8b70)
            w11 = w11 &+ Self.sigma0(w12) &+ w4 &+ Self.sigma1(w9)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w11, 0xc76c51a3)
            w12 = w12 &+ Self.sigma0(w13) &+ w5 &+ Self.sigma1(w10)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w12, 0xd192e819)
            w13 = w13 &+ Self.sigma0(w14) &+ w6 &+ Self.sigma1(w11)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w13, 0xd6990624)
            w14 = w14 &+ Self.sigma0(w15) &+ w7 &+ Self.sigma1(w12)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w14, 0xf40e3585)
            w15 = w15 &+ Self.sigma0(w0) &+ w8 &+ Self.sigma1(w13)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w15, 0x106aa070)
            w0 = w0 &+ Self.sigma0(w1) &+ w9 &+ Self.sigma1(w14)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w0, 0x19a4c116)
            w1 = w1 &+ Self.sigma0(w2) &+ w10 &+ Self.sigma1(w15)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w1, 0x1e376c08)
            w2 = w2 &+ Self.sigma0(w3) &+ w11 &+ Self.sigma1(w0)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w2, 0x2748774c)
            w3 = w3 &+ Self.sigma0(w4) &+ w12 &+ Self.sigma1(w1)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w3, 0x34b0bcb5)
            w4 = w4 &+ Self.sigma0(w5) &+ w13 &+ Self.sigma1(w2)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w4, 0x391c0cb3)
            w5 = w5 &+ Self.sigma0(w6) &+ w14 &+ Self.sigma1(w3)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w5, 0x4ed8aa4a)
            w6 = w6 &+ Self.sigma0(w7) &+ w15 &+ Self.sigma1(w4)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w6, 0x5b9cca4f)
            w7 = w7 &+ Self.sigma0(w8) &+ w0 &+ Self.sigma1(w5)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w7, 0x682e6ff3)
            w8 = w8 &+ Self.sigma0(w9) &+ w1 &+ Self.sigma1(w6)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w8, 0x748f82ee)
            w9 = w9 &+ Self.sigma0(w10) &+ w2 &+ Self.sigma1(w7)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w9, 0x78a5636f)
            w10 = w10 &+ Self.sigma0(w11) &+ w3 &+ Self.sigma1(w8)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w10, 0x84c87814)
            w11 = w11 &+ Self.sigma0(w12) &+ w4 &+ Self.sigma1(w9)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w11, 0x8cc70208)
            w12 = w12 &+ Self.sigma0(w13) &+ w5 &+ Self.sigma1(w10)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w12, 0x90befffa)
            w13 = w13 &+ Self.sigma0(w14) &+ w6 &+ Self.sigma1(w11)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w13, 0xa4506ceb)
            w14 = w14 &+ Self.sigma0(w15) &+ w7 &+ Self.sigma1(w12)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w14, 0xbef9a3f7)
            w15 = w15 &+ Self.sigma0(w0) &+ w8 &+ Self.sigma1(w13)
            Self.round(&a, &b, &c, &d, &e, &f, &g, &h, w15, 0xc67178f2)
            a &+= h0; b &+= h1; c &+= h2; d &+= h3; e &+= h4; f &+= h5; g &+= h6; h &+= h7
            h0 = a; h1 = b; h2 = c; h3 = d; h4 = e; h5 = f; h6 = g; h7 = h
            offset &+= Self.blockBytes
        }
        state.h0 = h0; state.h1 = h1; state.h2 = h2; state.h3 = h3; state.h4 = h4; state.h5 = h5; state.h6 = h6; state.h7 = h7
    }
    #endif
}
