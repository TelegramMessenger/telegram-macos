#if canImport(CommonCrypto)
import CommonCrypto
#endif

protocol BitSlicedLanes {
    static var zero: Self { get }
    static func ^ (lhs: Self, rhs: Self) -> Self
    static func ^= (lhs: inout Self, rhs: Self)
    static func & (lhs: Self, rhs: Self) -> Self
    static func | (lhs: Self, rhs: Self) -> Self
    static prefix func ~ (value: Self) -> Self
    func masked(_ bits: UInt64) -> Self
    func shiftedLeft(_ bits: UInt64) -> Self
    func shiftedRight(_ bits: UInt64) -> Self
}

extension BitSlicedLanes {
    @inline(__always)
    func transposedBits() -> Self {
        var lanes = self
        var swapped = (lanes ^ lanes.shiftedRight(7)).masked(0x00aa_00aa_00aa_00aa)
        lanes ^= swapped ^ swapped.shiftedLeft(7)
        swapped = (lanes ^ lanes.shiftedRight(14)).masked(0x0000_cccc_0000_cccc)
        lanes ^= swapped ^ swapped.shiftedLeft(14)
        swapped = (lanes ^ lanes.shiftedRight(28)).masked(0x0000_0000_f0f0_f0f0)
        return lanes ^ swapped ^ swapped.shiftedLeft(28)
    }
}

extension UInt64: BitSlicedLanes {
    @inline(__always) func masked(_ bits: UInt64) -> UInt64 { self & bits }
    @inline(__always) func shiftedLeft(_ bits: UInt64) -> UInt64 { self &<< bits }
    @inline(__always) func shiftedRight(_ bits: UInt64) -> UInt64 { self &>> bits }
}

extension SIMD4: BitSlicedLanes where Scalar == UInt64 {
    @inline(__always) func masked(_ bits: UInt64) -> SIMD4<UInt64> { self & bits }
    @inline(__always) func shiftedLeft(_ bits: UInt64) -> SIMD4<UInt64> { self &<< bits }
    @inline(__always) func shiftedRight(_ bits: UInt64) -> SIMD4<UInt64> { self &>> bits }
}

typealias BitSlicedSingle = BitSlicedState<UInt64>
typealias BitSlicedBlocks = BitSlicedState<SIMD4<UInt64>>

extension BitSlicedState where Lanes == UInt64 {
    init(firstWord: UInt64) {
        let a = firstWord.transposedBits()
        plane0 = a & 0xff
        plane1 = (a &>> 8) & 0xff
        plane2 = (a &>> 16) & 0xff
        plane3 = (a &>> 24) & 0xff
        plane4 = (a &>> 32) & 0xff
        plane5 = (a &>> 40) & 0xff
        plane6 = (a &>> 48) & 0xff
        plane7 = a &>> 56
    }

    @inline(__always)
    init(singleBlock first: UInt64, _ second: UInt64) {
        let a = first.transposedBits()
        let b = second.transposedBits()
        plane0 = (a & 0xff) | ((b & 0xff) &<< 8)
        plane1 = ((a &>> 8) & 0xff) | (((b &>> 8) & 0xff) &<< 8)
        plane2 = ((a &>> 16) & 0xff) | (((b &>> 16) & 0xff) &<< 8)
        plane3 = ((a &>> 24) & 0xff) | (((b &>> 24) & 0xff) &<< 8)
        plane4 = ((a &>> 32) & 0xff) | (((b &>> 32) & 0xff) &<< 8)
        plane5 = ((a &>> 40) & 0xff) | (((b &>> 40) & 0xff) &<< 8)
        plane6 = ((a &>> 48) & 0xff) | (((b &>> 48) & 0xff) &<< 8)
        plane7 = (a &>> 56) | ((b &>> 56) &<< 8)
    }

    @inline(__always)
    private func unpackWord(shift: UInt64) -> UInt64 {
        (((plane0 &>> shift) & 0xff)
            | (((plane1 &>> shift) & 0xff) &<< 8)
            | (((plane2 &>> shift) & 0xff) &<< 16)
            | (((plane3 &>> shift) & 0xff) &<< 24)
            | (((plane4 &>> shift) & 0xff) &<< 32)
            | (((plane5 &>> shift) & 0xff) &<< 40)
            | (((plane6 &>> shift) & 0xff) &<< 48)
            | (((plane7 &>> shift) & 0xff) &<< 56)).transposedBits()
    }

    var firstWord: UInt64 {
        unpackWord(shift: 0)
    }

    @inline(__always)
    func finishSingleBlock() -> (UInt64, UInt64) {
        (unpackWord(shift: 0), unpackWord(shift: 8))
    }
}

struct BitSlicedState<Lanes: BitSlicedLanes> {
    var plane0, plane1, plane2, plane3, plane4, plane5, plane6, plane7: Lanes

    init() {
        (plane0, plane1, plane2, plane3) = (.zero, .zero, .zero, .zero)
        (plane4, plane5, plane6, plane7) = (.zero, .zero, .zero, .zero)
    }

    init(_ p0: Lanes, _ p1: Lanes, _ p2: Lanes, _ p3: Lanes, _ p4: Lanes, _ p5: Lanes, _ p6: Lanes, _ p7: Lanes) {
        (plane0, plane1, plane2, plane3) = (p0, p1, p2, p3)
        (plane4, plane5, plane6, plane7) = (p4, p5, p6, p7)
    }

    @inline(never)
    static func ^= (left: inout BitSlicedState, right: BitSlicedState) {
        left.plane0 ^= right.plane0
        left.plane1 ^= right.plane1
        left.plane2 ^= right.plane2
        left.plane3 ^= right.plane3
        left.plane4 ^= right.plane4
        left.plane5 ^= right.plane5
        left.plane6 ^= right.plane6
        left.plane7 ^= right.plane7
    }

    @inline(never)
    mutating func shiftRows() {
        @inline(__always) func shifted(_ lanes: Lanes) -> Lanes {
            let odd = (lanes ^ lanes.shiftedRight(4)).masked(0x0a0a_0a0a_0a0a_0a0a)
            let halfway = lanes ^ odd ^ odd.shiftedLeft(4)
            let swapped = (halfway ^ halfway.shiftedRight(8)).masked(0x006c_006c_006c_006c)
            return halfway ^ swapped ^ swapped.shiftedLeft(8)
        }
        plane0 = shifted(plane0)
        plane1 = shifted(plane1)
        plane2 = shifted(plane2)
        plane3 = shifted(plane3)
        plane4 = shifted(plane4)
        plane5 = shifted(plane5)
        plane6 = shifted(plane6)
        plane7 = shifted(plane7)
    }

    mutating func mixColumns() {
        self = BitSlicedState(ColumnSums(self))
    }

    private struct ColumnSums {
        typealias Pair = (sum: Lanes, rest: Lanes)

        let plane0, plane1, plane2, plane3, plane4, plane5, plane6, plane7: Pair

        @inline(never)
        init(_ blocks: BitSlicedState) {
            @inline(__always) func pair(_ lanes: Lanes) -> Pair {
                let last = lanes.masked(0x1111_1111_1111_1111).shiftedLeft(3)
                let next = lanes.shiftedRight(1).masked(0x7777_7777_7777_7777) | last
                let sum = lanes ^ next
                let lower = sum.masked(0x3333_3333_3333_3333).shiftedLeft(2)
                let opposite = sum.shiftedRight(2).masked(0x3333_3333_3333_3333) | lower
                return (sum, next ^ opposite)
            }
            plane0 = pair(blocks.plane0)
            plane1 = pair(blocks.plane1)
            plane2 = pair(blocks.plane2)
            plane3 = pair(blocks.plane3)
            plane4 = pair(blocks.plane4)
            plane5 = pair(blocks.plane5)
            plane6 = pair(blocks.plane6)
            plane7 = pair(blocks.plane7)
        }
    }

    @inline(never)
    private init(_ columns: ColumnSums) {
        let high = columns.plane7.sum
        plane0 = columns.plane0.rest ^ high
        plane1 = columns.plane1.rest ^ columns.plane0.sum ^ high
        plane2 = columns.plane2.rest ^ columns.plane1.sum
        plane3 = columns.plane3.rest ^ columns.plane2.sum ^ high
        plane4 = columns.plane4.rest ^ columns.plane3.sum ^ high
        plane5 = columns.plane5.rest ^ columns.plane4.sum
        plane6 = columns.plane6.rest ^ columns.plane5.sum
        plane7 = columns.plane7.rest ^ columns.plane6.sum
    }

    mutating func substituteBytes() {
        let inputs = SubstitutionInputs(self)
        self = BitSlicedState(inputs, inverted: SubstitutionInverse(inputs))
    }

    @inline(never)
    private init(_ y: SubstitutionInputs, inverted t: SubstitutionInverse) {
        let z0 = t.t44 & y.y15, z1 = t.t37 & y.y6, z2 = t.t33 & y.x7
        let z3 = t.t43 & y.y16, z4 = t.t40 & y.y1, z5 = t.t29 & y.y7
        let z6 = t.t42 & y.y11, z7 = t.t45 & y.y17, z8 = t.t41 & y.y10
        let z9 = t.t44 & y.y12, z10 = t.t37 & y.y3, z11 = t.t33 & y.y4
        let z12 = t.t43 & y.y13, z13 = t.t40 & y.y5, z14 = t.t29 & y.y2
        let z15 = t.t42 & y.y9, z16 = t.t45 & y.y14, z17 = t.t41 & y.y8

        let t46 = z15 ^ z16, t48 = z5 ^ z13, t53 = z0 ^ z3
        let t57 = z2 ^ z12 ^ t53, t58 = z4 ^ t46, t59 = z3 ^ z6 ^ z7
        let t62 = z7 ^ z8 ^ t58, t63 = z9 ^ z10 ^ t58, t64 = z4 ^ t59
        let t65 = z14 ^ t57 ^ t62, t66 = z1 ^ t63
        let s3 = t53 ^ t66

        plane7 = t59 ^ t63
        plane6 = t64 ^ ~s3
        plane5 = z16 ^ z17 ^ ~(t64 ^ t65)
        plane4 = s3
        plane3 = z2 ^ z5 ^ t66
        plane2 = z10 ^ z11 ^ t65
        plane1 = z12 ^ t48 ^ ~t62
        plane0 = t48 ^ ~(t46 ^ t57)
    }

    private struct SubstitutionInputs {
        let x7, y1, y2, y3, y4, y5, y6, y7, y8, y9, y10, y11, y12, y13, y14, y15, y16, y17, y18, y19, y20, y21: Lanes

        @inline(never)
        init(_ blocks: BitSlicedState) {
            let x0 = blocks.plane7, x1 = blocks.plane6, x2 = blocks.plane5, x3 = blocks.plane4
            let x4 = blocks.plane3, x5 = blocks.plane2, x6 = blocks.plane1, x7 = blocks.plane0
            self.x7 = x7
            y14 = x3 ^ x5
            y13 = x0 ^ x6
            y9 = x0 ^ x3
            y8 = x0 ^ x5
            let t0 = x1 ^ x2
            y1 = t0 ^ x7
            y4 = y1 ^ x3
            y12 = y13 ^ y14
            y2 = y1 ^ x0
            y5 = y1 ^ x6
            y3 = y5 ^ y8
            let t1 = x4 ^ y12
            y15 = t1 ^ x5
            y20 = t1 ^ x1
            y6 = y15 ^ x7
            y10 = y15 ^ t0
            y11 = y20 ^ y9
            y7 = x7 ^ y11
            y17 = y10 ^ y11
            y19 = y10 ^ y8
            y16 = t0 ^ y11
            y21 = y13 ^ y16
            y18 = x0 ^ y16
        }
    }

    private struct SubstitutionInverse {
        let t29, t33, t37, t40, t41, t42, t43, t44, t45: Lanes

        @inline(never)
        init(_ y: SubstitutionInputs) {
            let t2 = y.y12 & y.y15, t7 = y.y13 & y.y16, t12 = y.y9 & y.y11
            let t4 = (y.y3 & y.y6) ^ t2, t6 = (y.y4 & y.x7) ^ t2
            let t9 = (y.y5 & y.y1) ^ t7, t11 = (y.y2 & y.y7) ^ t7
            let t14 = (y.y14 & y.y17) ^ t12, t16 = (y.y8 & y.y10) ^ t12
            let t21 = t4 ^ t14 ^ y.y20, t22 = t6 ^ t16 ^ y.y19
            let t23 = t9 ^ t14 ^ y.y21, t24 = t11 ^ t16 ^ y.y18

            let t25 = t21 ^ t22, t26 = t21 & t23
            let t27 = t24 ^ t26
            t29 = (t25 & t27) ^ t22
            t33 = ((t22 ^ t26) & (t23 ^ t24)) ^ t24
            let t36 = t24 & (t27 ^ t33)
            t37 = t36 ^ t23 ^ t33
            t40 = t25 ^ (t29 & (t27 ^ t36))
            t41 = t40 ^ t37
            t42 = t29 ^ t33
            t43 = t29 ^ t40
            t44 = t33 ^ t37
            t45 = t42 ^ t41
        }
    }
}

extension BitSlicedState where Lanes == SIMD4<UInt64> {
    static var byteCount: Int { 256 }
    static var wordCount: Int { byteCount / 8 }

    init(repeating first: UInt64, _ second: UInt64) {
        let tf = Lanes(repeating: first.transposedBits())
        let ts = Lanes(repeating: second.transposedBits())
        (plane0, plane2, plane4, plane6) = (tf, tf, tf, tf)
        (plane1, plane3, plane5, plane7) = (ts, ts, ts, ts)
        transposeBytes()
    }

    init(transposedCounterHead head: Lanes, tail: UInt64) {
        @inline(__always) func tailPlane(_ block: UInt64) -> Lanes {
            let first = tail &+ block
            return Lanes(first.byteSwapped, (first &+ 4).byteSwapped, (first &+ 8).byteSwapped, (first &+ 12).byteSwapped)
        }
        (plane0, plane2, plane4, plane6) = (head, head, head, head)
        (plane1, plane3, plane5, plane7) = (
            tailPlane(0).transposedBits(),
            tailPlane(1).transposedBits(),
            tailPlane(2).transposedBits(),
            tailPlane(3).transposedBits()
        )
        transposeBytes()
    }

    init(bytes: [UInt8]) {
        self.init(bytes: bytes, offset: 0)
    }

    init(bytes: [UInt8], offset: Int, count: Int) {
        if count == BitSlicedBlocks.byteCount {
            self.init(bytes: bytes, offset: offset)
        } else {
            self.init(bytes: bytes[offset ..< offset + count] + [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount - count))
        }
    }

    private init(bytes: [UInt8], offset: Int) {
        precondition(offset >= 0 && offset + BitSlicedBlocks.byteCount <= bytes.count)
        func lanes(_ group: Int) -> Lanes {
            Lanes(AES256.word(bytes, at: offset + group * 8), AES256.word(bytes, at: offset + (8 + group) * 8),
                  AES256.word(bytes, at: offset + (16 + group) * 8), AES256.word(bytes, at: offset + (24 + group) * 8))
        }
        (plane0, plane1, plane2, plane3) = (lanes(0), lanes(1), lanes(2), lanes(3))
        (plane4, plane5, plane6, plane7) = (lanes(4), lanes(5), lanes(6), lanes(7))
        transposeBits()
        transposeBytes()
    }

    var lane0: BitSlicedSingle {
        BitSlicedSingle(plane0[0] & 0xffff, plane1[0] & 0xffff, plane2[0] & 0xffff, plane3[0] & 0xffff,
                        plane4[0] & 0xffff, plane5[0] & 0xffff, plane6[0] & 0xffff, plane7[0] & 0xffff)
    }

    func write(to words: inout [UInt64]) {
        precondition(words.count == BitSlicedBlocks.wordCount)
        var blocks = self
        blocks.transposeBytes()
        blocks.transposeBits()
        for lane in 0 ..< 4 {
            words[lane * 8] = blocks.plane0[lane]
            words[lane * 8 + 1] = blocks.plane1[lane]
            words[lane * 8 + 2] = blocks.plane2[lane]
            words[lane * 8 + 3] = blocks.plane3[lane]
            words[lane * 8 + 4] = blocks.plane4[lane]
            words[lane * 8 + 5] = blocks.plane5[lane]
            words[lane * 8 + 6] = blocks.plane6[lane]
            words[lane * 8 + 7] = blocks.plane7[lane]
        }
    }

    func write(to bytes: inout [UInt8]) {
        precondition(bytes.count == BitSlicedBlocks.byteCount)
        var words = [UInt64](repeating: 0, count: BitSlicedBlocks.wordCount)
        write(to: &words)
        for index in 0 ..< BitSlicedBlocks.wordCount {
            AES256.storeWord(words[index], to: &bytes, at: index * 8)
        }
    }

    private mutating func transposeBits() {
        plane0 = plane0.transposedBits()
        plane1 = plane1.transposedBits()
        plane2 = plane2.transposedBits()
        plane3 = plane3.transposedBits()
        plane4 = plane4.transposedBits()
        plane5 = plane5.transposedBits()
        plane6 = plane6.transposedBits()
        plane7 = plane7.transposedBits()
    }

    private mutating func transposeBytes() {
        @inline(__always) func exchange(_ low: inout Lanes, _ high: inout Lanes, _ shift: UInt64, _ mask: UInt64) {
            let swapped = ((low &>> shift) ^ high) & mask
            high ^= swapped
            low ^= swapped &<< shift
        }
        exchange(&plane0, &plane4, 32, 0x0000_0000_ffff_ffff)
        exchange(&plane1, &plane5, 32, 0x0000_0000_ffff_ffff)
        exchange(&plane2, &plane6, 32, 0x0000_0000_ffff_ffff)
        exchange(&plane3, &plane7, 32, 0x0000_0000_ffff_ffff)
        exchange(&plane0, &plane2, 16, 0x0000_ffff_0000_ffff)
        exchange(&plane1, &plane3, 16, 0x0000_ffff_0000_ffff)
        exchange(&plane4, &plane6, 16, 0x0000_ffff_0000_ffff)
        exchange(&plane5, &plane7, 16, 0x0000_ffff_0000_ffff)
        exchange(&plane0, &plane1, 8, 0x00ff_00ff_00ff_00ff)
        exchange(&plane2, &plane3, 8, 0x00ff_00ff_00ff_00ff)
        exchange(&plane4, &plane5, 8, 0x00ff_00ff_00ff_00ff)
        exchange(&plane6, &plane7, 8, 0x00ff_00ff_00ff_00ff)
    }

    @inline(never)
    mutating func invertShiftRows() {
        @inline(__always) func shifted(_ lanes: Lanes) -> Lanes {
            let swapped = (lanes ^ (lanes &>> 8)) & 0x006c_006c_006c_006c
            let halfway = lanes ^ swapped ^ (swapped &<< 8)
            let odd = (halfway ^ (halfway &>> 4)) & 0x0a0a_0a0a_0a0a_0a0a
            return halfway ^ odd ^ (odd &<< 4)
        }
        plane0 = shifted(plane0)
        plane1 = shifted(plane1)
        plane2 = shifted(plane2)
        plane3 = shifted(plane3)
        plane4 = shifted(plane4)
        plane5 = shifted(plane5)
        plane6 = shifted(plane6)
        plane7 = shifted(plane7)
    }

    @inline(never)
    mutating func invertMixColumns() {
        @inline(__always) func diff2(_ lanes: Lanes) -> Lanes {
            lanes ^ (((lanes & 0x3333_3333_3333_3333) &<< 2) | ((lanes &>> 2) & 0x3333_3333_3333_3333))
        }
        let d0 = diff2(plane0), d1 = diff2(plane1), d2 = diff2(plane2), d3 = diff2(plane3)
        let d4 = diff2(plane4), d5 = diff2(plane5), d6 = diff2(plane6), d7 = diff2(plane7)
        let d67 = d6 ^ d7
        plane0 ^= d6
        plane1 ^= d67
        plane2 ^= d0 ^ d7
        plane3 ^= d1 ^ d6
        plane4 ^= d2 ^ d67
        plane5 ^= d3 ^ d7
        plane6 ^= d4
        plane7 ^= d5
        mixColumns()
    }

    mutating func invertSubstituteBytes() {
        invertAffineMap()
        substituteBytes()
        invertAffineMap()
    }

    private mutating func invertAffineMap() {
        let old = self
        plane0 = ~(old.plane2 ^ old.plane5 ^ old.plane7)
        plane1 = old.plane3 ^ old.plane6 ^ old.plane0
        plane2 = ~(old.plane4 ^ old.plane7 ^ old.plane1)
        plane3 = old.plane5 ^ old.plane0 ^ old.plane2
        plane4 = old.plane6 ^ old.plane1 ^ old.plane3
        plane5 = old.plane7 ^ old.plane2 ^ old.plane4
        plane6 = old.plane0 ^ old.plane3 ^ old.plane5
        plane7 = old.plane1 ^ old.plane4 ^ old.plane6
    }
}

public final class AES256 {
    public static let keyLength = 32
    public static let blockLength = 16

    static let rounds = 14
    private(set) var roundKeys: [BitSlicedBlocks]

    public init(key: [UInt8]) {
        precondition(key.count == AES256.keyLength)
        var schedule = [UInt64](repeating: 0, count: (AES256.rounds + 1) * 2)
        for index in 0 ..< AES256.keyLength / 8 {
            schedule[index] = AES256.word(key, at: index * 8)
        }
        var roundConstant: UInt64 = 1
        for index in 4 ..< schedule.count {
            var word = schedule[index - 1] >> 32
            if index % 4 == 0 {
                word = AES256.substitute((word >> 8 | word << 24) & 0xffff_ffff) ^ roundConstant
                roundConstant <<= 1
            } else if index % 4 == 2 {
                word = AES256.substitute(word)
            }
            let previous = schedule[index - 4] ^ word
            schedule[index] = previous ^ previous << 32
        }
        roundKeys = (0 ... AES256.rounds).map { BitSlicedBlocks(repeating: schedule[$0 * 2], schedule[$0 * 2 + 1]) }
        AES256.wipe(&schedule)
    }

    deinit {
        AES256.wipe(&roundKeys)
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
        AES256(key: key).applyCounterMode(counter: counter, input: input, count: count, output: &output)
        return true
        #endif
    }

    public func applyCounterMode(counter: [UInt8], input: [UInt8], output: inout [UInt8]) {
        applyCounterMode(counter: counter, input: input, count: input.count, output: &output)
    }

    func applyCounterMode(counter: [UInt8], input: [UInt8], count: Int, output: inout [UInt8]) {
        precondition(counter.count == AES256.blockLength)
        precondition(count >= 0 && count <= input.count && output.count >= count)
        let transposedHead = SIMD4<UInt64>(repeating: AES256.word(counter, at: 0).transposedBits())
        let tail = AES256.word(counter, at: 8).byteSwapped
        var keystream = [UInt64](repeating: 0, count: BitSlicedBlocks.wordCount)
        defer {
            AES256.wipe(&keystream)
        }
        for start in stride(from: 0, to: count, by: BitSlicedBlocks.byteCount) {
            var blocks = BitSlicedBlocks(transposedCounterHead: transposedHead, tail: tail &+ UInt64(start / AES256.blockLength))
            AES256.encrypt(&blocks, roundKeys: roundKeys)
            blocks.write(to: &keystream)
            let whole = min(BitSlicedBlocks.byteCount, count - start) / 8
            for index in 0 ..< whole {
                let place = start + index * 8
                AES256.combine(input, keystream[index], at: place, into: &output, outputAt: place)
            }
            for place in start + whole * 8 ..< min(start + BitSlicedBlocks.byteCount, count) {
                output[place] = input[place] ^ UInt8(truncatingIfNeeded: keystream[whole] >> UInt64(place % 8 * 8))
            }
        }
    }

    @inline(__always)
    static func combine(_ input: [UInt8], _ word: UInt64, at place: Int, into output: inout [UInt8], outputAt: Int) {
        output[outputAt] = input[place] ^ UInt8(truncatingIfNeeded: word)
        output[outputAt + 1] = input[place + 1] ^ UInt8(truncatingIfNeeded: word >> 8)
        output[outputAt + 2] = input[place + 2] ^ UInt8(truncatingIfNeeded: word >> 16)
        output[outputAt + 3] = input[place + 3] ^ UInt8(truncatingIfNeeded: word >> 24)
        output[outputAt + 4] = input[place + 4] ^ UInt8(truncatingIfNeeded: word >> 32)
        output[outputAt + 5] = input[place + 5] ^ UInt8(truncatingIfNeeded: word >> 40)
        output[outputAt + 6] = input[place + 6] ^ UInt8(truncatingIfNeeded: word >> 48)
        output[outputAt + 7] = input[place + 7] ^ UInt8(truncatingIfNeeded: word >> 56)
    }

    @inline(__always)
    static func storeWord(_ word: UInt64, to output: inout [UInt8], at place: Int) {
        output[place] = UInt8(truncatingIfNeeded: word)
        output[place + 1] = UInt8(truncatingIfNeeded: word >> 8)
        output[place + 2] = UInt8(truncatingIfNeeded: word >> 16)
        output[place + 3] = UInt8(truncatingIfNeeded: word >> 24)
        output[place + 4] = UInt8(truncatingIfNeeded: word >> 32)
        output[place + 5] = UInt8(truncatingIfNeeded: word >> 40)
        output[place + 6] = UInt8(truncatingIfNeeded: word >> 48)
        output[place + 7] = UInt8(truncatingIfNeeded: word >> 56)
    }

    static func encrypt<Lanes: BitSlicedLanes>(_ blocks: inout BitSlicedState<Lanes>, roundKeys: [BitSlicedState<Lanes>]) {
        blocks ^= roundKeys[0]
        for round in 1 ... AES256.rounds {
            blocks.substituteBytes()
            blocks.shiftRows()
            if round < AES256.rounds {
                blocks.mixColumns()
            }
            blocks ^= roundKeys[round]
        }
    }

    func decrypt(_ blocks: inout BitSlicedBlocks) {
        let roundKeys = self.roundKeys
        blocks ^= roundKeys[AES256.rounds]
        for round in (0 ..< AES256.rounds).reversed() {
            blocks.invertShiftRows()
            blocks.invertSubstituteBytes()
            blocks ^= roundKeys[round]
            if round > 0 {
                blocks.invertMixColumns()
            }
        }
    }

    @inline(__always)
    static func word(_ bytes: [UInt8], at start: Int) -> UInt64 {
        UInt64(bytes[start])
            | UInt64(bytes[start + 1]) << 8
            | UInt64(bytes[start + 2]) << 16
            | UInt64(bytes[start + 3]) << 24
            | UInt64(bytes[start + 4]) << 32
            | UInt64(bytes[start + 5]) << 40
            | UInt64(bytes[start + 6]) << 48
            | UInt64(bytes[start + 7]) << 56
    }

    private static func substitute(_ word: UInt64) -> UInt64 {
        var blocks = BitSlicedSingle(firstWord: word)
        blocks.substituteBytes()
        return blocks.firstWord & 0xffff_ffff
    }

    @inline(never)
    static func wipe(_ words: inout [UInt64]) {
        for index in words.indices {
            words[index] = 0
        }
    }

    @inline(never)
    static func wipe<Lanes: BitSlicedLanes>(_ keys: inout [BitSlicedState<Lanes>]) {
        for index in keys.indices {
            keys[index] = BitSlicedState()
        }
    }
}
