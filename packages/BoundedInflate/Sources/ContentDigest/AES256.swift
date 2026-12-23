#if canImport(CommonCrypto)
import CommonCrypto
#endif

struct BitSlicedBlocks {
    static let byteCount = 64

    var planes: SIMD8<UInt64>

    init(planes: SIMD8<UInt64>) {
        self.planes = planes
    }

    init(bytes: [UInt8]) {
        precondition(bytes.count == BitSlicedBlocks.byteCount)
        var planes = SIMD8<UInt64>()
        for group in 0 ..< 8 {
            var word: UInt64 = 0
            for index in 0 ..< 8 {
                word |= UInt64(bytes[group * 8 + index]) << UInt64(index * 8)
            }
            word = BitSlicedBlocks.transpose(word)
            for plane in 0 ..< 8 {
                planes[plane] |= ((word >> UInt64(plane * 8)) & 0xff) << UInt64(group * 8)
            }
        }
        self.planes = planes
    }

    func write(to bytes: inout [UInt8]) {
        precondition(bytes.count == BitSlicedBlocks.byteCount)
        for group in 0 ..< 8 {
            var word: UInt64 = 0
            for plane in 0 ..< 8 {
                word |= ((self.planes[plane] >> UInt64(group * 8)) & 0xff) << UInt64(plane * 8)
            }
            word = BitSlicedBlocks.transpose(word)
            for index in 0 ..< 8 {
                bytes[group * 8 + index] = UInt8(truncatingIfNeeded: word >> UInt64(index * 8))
            }
        }
    }

    private static func transpose(_ word: UInt64) -> UInt64 {
        var word = word
        var swapped = (word ^ (word >> 7)) & 0x00aa_00aa_00aa_00aa
        word ^= swapped ^ (swapped << 7)
        swapped = (word ^ (word >> 14)) & 0x0000_cccc_0000_cccc
        word ^= swapped ^ (swapped << 14)
        swapped = (word ^ (word >> 28)) & 0x0000_0000_f0f0_f0f0
        word ^= swapped ^ (swapped << 28)
        return word
    }

    mutating func shiftRows() {
        let lanes = self.planes
        var shifted = lanes & 0x1111_1111_1111_1111
        shifted |= ((lanes & 0x2220_2220_2220_2220) &>> 4) | ((lanes & 0x0002_0002_0002_0002) &<< 12)
        shifted |= ((lanes & 0x4400_4400_4400_4400) &>> 8) | ((lanes & 0x0044_0044_0044_0044) &<< 8)
        shifted |= ((lanes & 0x8000_8000_8000_8000) &>> 12) | ((lanes & 0x0888_0888_0888_0888) &<< 4)
        self.planes = shifted
    }

    mutating func mixColumns() {
        let next = ((self.planes &>> 1) & 0x7777_7777_7777_7777) | ((self.planes & 0x1111_1111_1111_1111) &<< 3)
        let sum = self.planes ^ next
        let opposite = ((sum &>> 2) & 0x3333_3333_3333_3333) | ((sum & 0x3333_3333_3333_3333) &<< 2)
        let high = sum[7]
        let doubled = SIMD8(high, sum[0] ^ high, sum[1], sum[2] ^ high, sum[3] ^ high, sum[4], sum[5], sum[6])
        self.planes = doubled ^ next ^ opposite
    }

    mutating func substituteBytes() {
        let x0 = self.planes[7], x1 = self.planes[6], x2 = self.planes[5], x3 = self.planes[4]
        let x4 = self.planes[3], x5 = self.planes[2], x6 = self.planes[1], x7 = self.planes[0]

        let y14 = x3 ^ x5, y13 = x0 ^ x6, y9 = x0 ^ x3, y8 = x0 ^ x5
        let t0 = x1 ^ x2
        let y1 = t0 ^ x7
        let y4 = y1 ^ x3, y12 = y13 ^ y14, y2 = y1 ^ x0, y5 = y1 ^ x6
        let y3 = y5 ^ y8
        let t1 = x4 ^ y12
        let y15 = t1 ^ x5, y20 = t1 ^ x1
        let y6 = y15 ^ x7, y10 = y15 ^ t0, y11 = y20 ^ y9
        let y7 = x7 ^ y11, y17 = y10 ^ y11, y19 = y10 ^ y8, y16 = t0 ^ y11
        let y21 = y13 ^ y16, y18 = x0 ^ y16

        let t2 = y12 & y15, t7 = y13 & y16, t12 = y9 & y11
        let t4 = (y3 & y6) ^ t2, t6 = (y4 & x7) ^ t2
        let t9 = (y5 & y1) ^ t7, t11 = (y2 & y7) ^ t7
        let t14 = (y14 & y17) ^ t12, t16 = (y8 & y10) ^ t12
        let t21 = t4 ^ t14 ^ y20, t22 = t6 ^ t16 ^ y19
        let t23 = t9 ^ t14 ^ y21, t24 = t11 ^ t16 ^ y18

        let t25 = t21 ^ t22, t26 = t21 & t23
        let t27 = t24 ^ t26
        let t29 = (t25 & t27) ^ t22
        let t33 = ((t22 ^ t26) & (t23 ^ t24)) ^ t24
        let t36 = t24 & (t27 ^ t33)
        let t37 = t36 ^ t23 ^ t33
        let t40 = t25 ^ (t29 & (t27 ^ t36))
        let t41 = t40 ^ t37, t42 = t29 ^ t33, t43 = t29 ^ t40, t44 = t33 ^ t37
        let t45 = t42 ^ t41

        let z0 = t44 & y15, z1 = t37 & y6, z2 = t33 & x7
        let z3 = t43 & y16, z4 = t40 & y1, z5 = t29 & y7
        let z6 = t42 & y11, z7 = t45 & y17, z8 = t41 & y10
        let z9 = t44 & y12, z10 = t37 & y3, z11 = t33 & y4
        let z12 = t43 & y13, z13 = t40 & y5, z14 = t29 & y2
        let z15 = t42 & y9, z16 = t45 & y14, z17 = t41 & y8

        let t46 = z15 ^ z16, t48 = z5 ^ z13, t53 = z0 ^ z3
        let t57 = z2 ^ z12 ^ t53, t58 = z4 ^ t46, t59 = z3 ^ z6 ^ z7
        let t62 = z7 ^ z8 ^ t58, t63 = z9 ^ z10 ^ t58, t64 = z4 ^ t59
        let t65 = z14 ^ t57 ^ t62, t66 = z1 ^ t63
        let s3 = t53 ^ t66

        self.planes[7] = t59 ^ t63
        self.planes[6] = t64 ^ ~s3
        self.planes[5] = z16 ^ z17 ^ ~(t64 ^ t65)
        self.planes[4] = s3
        self.planes[3] = z2 ^ z5 ^ t66
        self.planes[2] = z10 ^ z11 ^ t65
        self.planes[1] = z12 ^ t48 ^ ~t62
        self.planes[0] = t48 ^ ~(t46 ^ t57)
    }
}

public final class AES256 {
    public static let keyLength = 32
    public static let blockLength = 16
    static let carriedCounterLength = 8

    private static let rounds = 14
    private static let blocksPerPass = BitSlicedBlocks.byteCount / blockLength

    private var roundKeys: [SIMD8<UInt64>]

    public init(key: [UInt8]) {
        precondition(key.count == AES256.keyLength)
        var schedule = key
        schedule.reserveCapacity((AES256.rounds + 1) * AES256.blockLength)
        var roundConstant: UInt8 = 1
        while schedule.count < (AES256.rounds + 1) * AES256.blockLength {
            var word = Array(schedule.suffix(4))
            if schedule.count % AES256.keyLength == 0 {
                word = AES256.substitute([word[1], word[2], word[3], word[0]])
                word[0] ^= roundConstant
                roundConstant <<= 1
            } else if schedule.count % AES256.keyLength == AES256.blockLength {
                word = AES256.substitute(word)
            }
            for byte in word {
                schedule.append(schedule[schedule.count - AES256.keyLength] ^ byte)
            }
            AES256.wipe(&word)
        }
        self.roundKeys = (0 ... AES256.rounds).map { round in
            let start = round * AES256.blockLength
            var blocks = Array(repeatElement(schedule[start ..< start + AES256.blockLength], count: AES256.blocksPerPass).joined())
            defer {
                AES256.wipe(&blocks)
            }
            return BitSlicedBlocks(bytes: blocks).planes
        }
        AES256.wipe(&schedule)
    }

    deinit {
        self.wipe()
    }

    public static func applyCounterMode(key: [UInt8], counter: [UInt8], input: [UInt8], count: Int, output: inout [UInt8]) -> Bool {
        guard key.count == keyLength, counter.count == blockLength, count >= 0, count <= input.count, count <= output.count else {
            return false
        }
        #if canImport(CommonCrypto)
        var cryptor: CCCryptorRef?
        let created = CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), counter, key, key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        guard created == CCCryptorStatus(kCCSuccess), let cryptor = cryptor else {
            return false
        }
        defer {
            CCCryptorRelease(cryptor)
        }
        guard count > 0 else {
            return true
        }
        var moved = 0
        let updated = CCCryptorUpdate(cryptor, input, count, &output, output.count, &moved)
        return updated == CCCryptorStatus(kCCSuccess) && moved == count
        #else
        AES256(key: key).applyCounterMode(counter: counter, input: count == input.count ? input : Array(input[0 ..< count]), output: &output)
        return true
        #endif
    }

    public func applyCounterMode(counter: [UInt8], input: [UInt8], output: inout [UInt8]) {
        precondition(counter.count == AES256.blockLength)
        precondition(output.count >= input.count)
        var counter = counter
        var keystream = [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount)
        defer {
            AES256.wipe(&keystream)
        }
        for start in stride(from: 0, to: input.count, by: keystream.count) {
            for block in 0 ..< AES256.blocksPerPass {
                for index in counter.indices {
                    keystream[block * AES256.blockLength + index] = counter[index]
                }
                AES256.increment(&counter)
            }
            self.encrypt(&keystream)
            for index in 0 ..< min(keystream.count, input.count - start) {
                output[start + index] = input[start + index] ^ keystream[index]
            }
        }
    }

    private func encrypt(_ bytes: inout [UInt8]) {
        var blocks = BitSlicedBlocks(bytes: bytes)
        blocks.planes ^= self.roundKeys[0]
        for round in 1 ... AES256.rounds {
            blocks.substituteBytes()
            blocks.shiftRows()
            if round < AES256.rounds {
                blocks.mixColumns()
            }
            blocks.planes ^= self.roundKeys[round]
        }
        blocks.write(to: &bytes)
    }

    private static func increment(_ counter: inout [UInt8]) {
        for index in counter.indices.suffix(AES256.carriedCounterLength).reversed() {
            counter[index] &+= 1
            if counter[index] != 0 {
                return
            }
        }
    }

    private static func substitute(_ word: [UInt8]) -> [UInt8] {
        var bytes = word + [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount - word.count)
        defer {
            AES256.wipe(&bytes)
        }
        var blocks = BitSlicedBlocks(bytes: bytes)
        blocks.substituteBytes()
        blocks.write(to: &bytes)
        return Array(bytes.prefix(word.count))
    }

    @inline(never)
    private static func wipe(_ bytes: inout [UInt8]) {
        for index in bytes.indices {
            bytes[index] = 0
        }
    }

    @inline(never)
    private func wipe() {
        for index in self.roundKeys.indices {
            self.roundKeys[index] = SIMD8()
        }
    }
}
