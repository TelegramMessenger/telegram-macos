public enum SHA512Digest {
    private static let blockBytes = 128
    private static let initialState: [UInt64] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
    ]
    private static let roundConstants: [UInt64] = [
        0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
        0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
        0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
        0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
        0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
        0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
        0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
        0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
        0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
        0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
        0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
        0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
        0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
        0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
        0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
        0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
        0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
        0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
        0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
        0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
    ]

    struct Hasher {
        private var state = SHA512Digest.initialState
        private var pending: [UInt8] = []
        private var length: UInt64 = 0

        init() {}

        mutating func update(_ bytes: [UInt8]) {
            if pending.isEmpty {
                let count = bytes.count
                guard count > 0 else { return }
                length &+= UInt64(count)
                let blocks = count / SHA512Digest.blockBytes
                if blocks > 0 { SHA512Digest.compress(bytes, blocks: blocks, into: &state) }
                let rest = blocks * SHA512Digest.blockBytes
                if rest < count {
                    if pending.capacity < SHA512Digest.blockBytes { pending.reserveCapacity(SHA512Digest.blockBytes) }
                    pending.append(contentsOf: bytes[rest ..< count])
                }
                return
            }
            update(bytes[...])
        }

        mutating func update(_ bytes: ArraySlice<UInt8>) {
            let count = bytes.count
            guard count > 0 else { return }
            length &+= UInt64(count)
            var offset = bytes.startIndex
            let end = bytes.endIndex
            if !pending.isEmpty {
                let need = SHA512Digest.blockBytes - pending.count
                let take = min(need, count)
                pending.append(contentsOf: bytes[offset ..< offset + take])
                offset += take
                guard pending.count == SHA512Digest.blockBytes else { return }
                SHA512Digest.compress(pending, blocks: 1, into: &state)
                pending.removeAll(keepingCapacity: true)
            }
            let remaining = end - offset
            let blocks = remaining / SHA512Digest.blockBytes
            if blocks > 0 {
                SHA512Digest.compressSlice(bytes, from: offset, blocks: blocks, into: &state)
                offset += blocks * SHA512Digest.blockBytes
            }
            if offset < end {
                if pending.capacity < SHA512Digest.blockBytes { pending.reserveCapacity(SHA512Digest.blockBytes) }
                pending.append(contentsOf: bytes[offset ..< end])
            }
        }

        mutating func finalize() -> [UInt8] {
            let rest = pending.count
            let tailCount = rest < SHA512Digest.blockBytes - 16 ? SHA512Digest.blockBytes : SHA512Digest.blockBytes * 2
            var tail = [UInt8](repeating: 0, count: tailCount)
            for index in 0 ..< rest { tail[index] = pending[index] }
            tail[rest] = 0x80
            let bitLength = length.multipliedFullWidth(by: 8)
            for index in 0 ..< 8 {
                tail[tailCount - 1 - index] = UInt8(truncatingIfNeeded: bitLength.low &>> UInt64(index * 8))
                tail[tailCount - 9 - index] = UInt8(truncatingIfNeeded: bitLength.high &>> UInt64(index * 8))
            }
            SHA512Digest.compress(tail, blocks: tailCount / SHA512Digest.blockBytes, into: &state)
            return SHA512Digest.encode(state)
        }
    }

    public static func hash(_ message: [UInt8]) -> [UInt8] {
        let whole = message.count / blockBytes * blockBytes, rest = message.count - whole
        var tail = [UInt8](repeating: 0, count: rest < blockBytes - 16 ? blockBytes : blockBytes * 2)
        for index in 0 ..< rest { tail[index] = message[whole + index] }
        tail[rest] = 0x80
        let bitLength = UInt64(message.count).multipliedFullWidth(by: 8)
        for index in 0 ..< 8 {
            tail[tail.count - 1 - index] = UInt8(truncatingIfNeeded: bitLength.low &>> UInt64(index * 8))
            tail[tail.count - 9 - index] = UInt8(truncatingIfNeeded: bitLength.high &>> UInt64(index * 8))
        }
        var state = initialState
        compress(message, blocks: whole / blockBytes, into: &state)
        compress(tail, blocks: tail.count / blockBytes, into: &state)
        return encode(state)
    }

    private static func encode(_ state: [UInt64]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 64)
        for index in 0 ..< 8 {
            let w = state[index]
            let base = index * 8
            out[base] = UInt8(truncatingIfNeeded: w &>> 56)
            out[base + 1] = UInt8(truncatingIfNeeded: w &>> 48)
            out[base + 2] = UInt8(truncatingIfNeeded: w &>> 40)
            out[base + 3] = UInt8(truncatingIfNeeded: w &>> 32)
            out[base + 4] = UInt8(truncatingIfNeeded: w &>> 24)
            out[base + 5] = UInt8(truncatingIfNeeded: w &>> 16)
            out[base + 6] = UInt8(truncatingIfNeeded: w &>> 8)
            out[base + 7] = UInt8(truncatingIfNeeded: w)
        }
        return out
    }

    @inline(__always)
    private static func rotateRight(_ value: UInt64, _ count: UInt64) -> UInt64 { value &>> count | value &<< (64 &- count) }

    @inline(__always)
    private static func word(_ bytes: [UInt8], _ place: Int) -> UInt64 {
        let high = UInt64(bytes[place]) &<< 24 | UInt64(bytes[place &+ 1]) &<< 16 | UInt64(bytes[place &+ 2]) &<< 8 | UInt64(bytes[place &+ 3])
        let low = UInt64(bytes[place &+ 4]) &<< 24 | UInt64(bytes[place &+ 5]) &<< 16 | UInt64(bytes[place &+ 6]) &<< 8 | UInt64(bytes[place &+ 7])
        return high &<< 32 | low
    }

    @inline(__always)
    private static func wordSlice(_ bytes: ArraySlice<UInt8>, _ place: Int) -> UInt64 {
        let high = UInt64(bytes[place]) &<< 24 | UInt64(bytes[place &+ 1]) &<< 16 | UInt64(bytes[place &+ 2]) &<< 8 | UInt64(bytes[place &+ 3])
        let low = UInt64(bytes[place &+ 4]) &<< 24 | UInt64(bytes[place &+ 5]) &<< 16 | UInt64(bytes[place &+ 6]) &<< 8 | UInt64(bytes[place &+ 7])
        return high &<< 32 | low
    }

    @inline(__always)
    private static func mixed(_ word: UInt64, _ early: UInt64, _ middle: UInt64, _ late: UInt64) -> UInt64 {
        let first = rotateRight(early, 1) ^ rotateRight(early, 8) ^ early &>> 7
        return word &+ first &+ middle &+ (rotateRight(late, 19) ^ rotateRight(late, 61) ^ late &>> 6)
    }

    @inline(__always)
    private static func round(_ a: UInt64, _ b: UInt64, _ c: UInt64, _ d: inout UInt64, _ e: UInt64, _ f: UInt64, _ g: UInt64, _ h: inout UInt64, _ word: UInt64) {
        let first = h &+ (rotateRight(e, 14) ^ rotateRight(e, 18) ^ rotateRight(e, 41)) &+ ((f ^ g) & e ^ g) &+ word
        d = d &+ first
        h = first &+ (rotateRight(a, 28) ^ rotateRight(a, 34) ^ rotateRight(a, 39)) &+ (a & b | c & (a | b))
    }

    private static func compress(_ bytes: [UInt8], blocks: Int, into state: inout [UInt64]) {
        let constants = roundConstants
        var a = state[0], b = state[1], c = state[2], d = state[3], e = state[4], f = state[5], g = state[6], h = state[7]
        for block in 0 ..< blocks {
            let start = block &* blockBytes, before = (a, b, c, d, e, f, g, h)
            var w0 = word(bytes, start &+ 0), w1 = word(bytes, start &+ 8), w2 = word(bytes, start &+ 16), w3 = word(bytes, start &+ 24)
            var w4 = word(bytes, start &+ 32), w5 = word(bytes, start &+ 40), w6 = word(bytes, start &+ 48), w7 = word(bytes, start &+ 56)
            var w8 = word(bytes, start &+ 64), w9 = word(bytes, start &+ 72), w10 = word(bytes, start &+ 80), w11 = word(bytes, start &+ 88)
            var w12 = word(bytes, start &+ 96), w13 = word(bytes, start &+ 104), w14 = word(bytes, start &+ 112), w15 = word(bytes, start &+ 120)
            for first in stride(from: 0, to: 80, by: 16) {
                if first > 0 {
                    w0 = Self.mixed(w0, w1, w9, w14); w1 = Self.mixed(w1, w2, w10, w15)
                    w2 = Self.mixed(w2, w3, w11, w0); w3 = Self.mixed(w3, w4, w12, w1)
                    w4 = Self.mixed(w4, w5, w13, w2); w5 = Self.mixed(w5, w6, w14, w3)
                    w6 = Self.mixed(w6, w7, w15, w4); w7 = Self.mixed(w7, w8, w0, w5)
                    w8 = Self.mixed(w8, w9, w1, w6); w9 = Self.mixed(w9, w10, w2, w7)
                    w10 = Self.mixed(w10, w11, w3, w8); w11 = Self.mixed(w11, w12, w4, w9)
                    w12 = Self.mixed(w12, w13, w5, w10); w13 = Self.mixed(w13, w14, w6, w11)
                    w14 = Self.mixed(w14, w15, w7, w12); w15 = Self.mixed(w15, w0, w8, w13)
                }
                Self.round(a, b, c, &d, e, f, g, &h, w0 &+ constants[first])
                Self.round(h, a, b, &c, d, e, f, &g, w1 &+ constants[first &+ 1])
                Self.round(g, h, a, &b, c, d, e, &f, w2 &+ constants[first &+ 2])
                Self.round(f, g, h, &a, b, c, d, &e, w3 &+ constants[first &+ 3])
                Self.round(e, f, g, &h, a, b, c, &d, w4 &+ constants[first &+ 4])
                Self.round(d, e, f, &g, h, a, b, &c, w5 &+ constants[first &+ 5])
                Self.round(c, d, e, &f, g, h, a, &b, w6 &+ constants[first &+ 6])
                Self.round(b, c, d, &e, f, g, h, &a, w7 &+ constants[first &+ 7])
                Self.round(a, b, c, &d, e, f, g, &h, w8 &+ constants[first &+ 8])
                Self.round(h, a, b, &c, d, e, f, &g, w9 &+ constants[first &+ 9])
                Self.round(g, h, a, &b, c, d, e, &f, w10 &+ constants[first &+ 10])
                Self.round(f, g, h, &a, b, c, d, &e, w11 &+ constants[first &+ 11])
                Self.round(e, f, g, &h, a, b, c, &d, w12 &+ constants[first &+ 12])
                Self.round(d, e, f, &g, h, a, b, &c, w13 &+ constants[first &+ 13])
                Self.round(c, d, e, &f, g, h, a, &b, w14 &+ constants[first &+ 14])
                Self.round(b, c, d, &e, f, g, h, &a, w15 &+ constants[first &+ 15])
            }
            (a, b, c, d) = (a &+ before.0, b &+ before.1, c &+ before.2, d &+ before.3)
            (e, f, g, h) = (e &+ before.4, f &+ before.5, g &+ before.6, h &+ before.7)
        }
        state = [a, b, c, d, e, f, g, h]
    }

    private static func compressSlice(_ bytes: ArraySlice<UInt8>, from offset: Int, blocks: Int, into state: inout [UInt64]) {
        let constants = roundConstants
        var a = state[0], b = state[1], c = state[2], d = state[3], e = state[4], f = state[5], g = state[6], h = state[7]
        for block in 0 ..< blocks {
            let start = offset &+ block &* blockBytes, before = (a, b, c, d, e, f, g, h)
            var w0 = wordSlice(bytes, start &+ 0), w1 = wordSlice(bytes, start &+ 8), w2 = wordSlice(bytes, start &+ 16), w3 = wordSlice(bytes, start &+ 24)
            var w4 = wordSlice(bytes, start &+ 32), w5 = wordSlice(bytes, start &+ 40), w6 = wordSlice(bytes, start &+ 48), w7 = wordSlice(bytes, start &+ 56)
            var w8 = wordSlice(bytes, start &+ 64), w9 = wordSlice(bytes, start &+ 72), w10 = wordSlice(bytes, start &+ 80), w11 = wordSlice(bytes, start &+ 88)
            var w12 = wordSlice(bytes, start &+ 96), w13 = wordSlice(bytes, start &+ 104), w14 = wordSlice(bytes, start &+ 112), w15 = wordSlice(bytes, start &+ 120)
            for first in stride(from: 0, to: 80, by: 16) {
                if first > 0 {
                    w0 = Self.mixed(w0, w1, w9, w14); w1 = Self.mixed(w1, w2, w10, w15)
                    w2 = Self.mixed(w2, w3, w11, w0); w3 = Self.mixed(w3, w4, w12, w1)
                    w4 = Self.mixed(w4, w5, w13, w2); w5 = Self.mixed(w5, w6, w14, w3)
                    w6 = Self.mixed(w6, w7, w15, w4); w7 = Self.mixed(w7, w8, w0, w5)
                    w8 = Self.mixed(w8, w9, w1, w6); w9 = Self.mixed(w9, w10, w2, w7)
                    w10 = Self.mixed(w10, w11, w3, w8); w11 = Self.mixed(w11, w12, w4, w9)
                    w12 = Self.mixed(w12, w13, w5, w10); w13 = Self.mixed(w13, w14, w6, w11)
                    w14 = Self.mixed(w14, w15, w7, w12); w15 = Self.mixed(w15, w0, w8, w13)
                }
                Self.round(a, b, c, &d, e, f, g, &h, w0 &+ constants[first])
                Self.round(h, a, b, &c, d, e, f, &g, w1 &+ constants[first &+ 1])
                Self.round(g, h, a, &b, c, d, e, &f, w2 &+ constants[first &+ 2])
                Self.round(f, g, h, &a, b, c, d, &e, w3 &+ constants[first &+ 3])
                Self.round(e, f, g, &h, a, b, c, &d, w4 &+ constants[first &+ 4])
                Self.round(d, e, f, &g, h, a, b, &c, w5 &+ constants[first &+ 5])
                Self.round(c, d, e, &f, g, h, a, &b, w6 &+ constants[first &+ 6])
                Self.round(b, c, d, &e, f, g, h, &a, w7 &+ constants[first &+ 7])
                Self.round(a, b, c, &d, e, f, g, &h, w8 &+ constants[first &+ 8])
                Self.round(h, a, b, &c, d, e, f, &g, w9 &+ constants[first &+ 9])
                Self.round(g, h, a, &b, c, d, e, &f, w10 &+ constants[first &+ 10])
                Self.round(f, g, h, &a, b, c, d, &e, w11 &+ constants[first &+ 11])
                Self.round(e, f, g, &h, a, b, c, &d, w12 &+ constants[first &+ 12])
                Self.round(d, e, f, &g, h, a, b, &c, w13 &+ constants[first &+ 13])
                Self.round(c, d, e, &f, g, h, a, &b, w14 &+ constants[first &+ 14])
                Self.round(b, c, d, &e, f, g, h, &a, w15 &+ constants[first &+ 15])
            }
            (a, b, c, d) = (a &+ before.0, b &+ before.1, c &+ before.2, d &+ before.3)
            (e, f, g, h) = (e &+ before.4, f &+ before.5, g &+ before.6, h &+ before.7)
        }
        state = [a, b, c, d, e, f, g, h]
    }
}
