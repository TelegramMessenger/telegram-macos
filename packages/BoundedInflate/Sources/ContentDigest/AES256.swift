struct BitSlicedBlocks {
    typealias Lanes = SIMD4<UInt64>

    static let byteCount = 256
    static let wordCount = byteCount / 8

    private var plane0, plane1, plane2, plane3, plane4, plane5, plane6, plane7: Lanes

    init() {
        (self.plane0, self.plane1, self.plane2, self.plane3) = (Lanes(), Lanes(), Lanes(), Lanes())
        (self.plane4, self.plane5, self.plane6, self.plane7) = (Lanes(), Lanes(), Lanes(), Lanes())
    }

    init(firstWord: UInt64) {
        self.init()
        self.plane0[0] = firstWord
        self.transposeBits()
        self.transposeBytes()
    }

    init(repeating first: UInt64, _ second: UInt64) {
        self.init(first: Lanes(repeating: first)) { _ in Lanes(repeating: second) }
    }

    init(counterHead: UInt64, tail: UInt64) {
        self.init(first: Lanes(repeating: counterHead)) { block in
            let first = tail &+ block
            return Lanes(first.byteSwapped, (first &+ 4).byteSwapped, (first &+ 8).byteSwapped, (first &+ 12).byteSwapped)
        }
    }

    @inline(__always)
    private init(first: Lanes, second: (UInt64) -> Lanes) {
        (self.plane0, self.plane2, self.plane4, self.plane6) = (first, first, first, first)
        (self.plane1, self.plane3, self.plane5, self.plane7) = (second(0), second(1), second(2), second(3))
        self.transposeBits()
        self.transposeBytes()
    }

    init(bytes: [UInt8]) {
        precondition(bytes.count == BitSlicedBlocks.byteCount)
        self.init()
        func lanes(_ group: Int) -> Lanes {
            var lanes = Lanes()
            for lane in 0 ..< 4 {
                for index in 0 ..< 8 {
                    lanes[lane] |= UInt64(bytes[(lane * 8 + group) * 8 + index]) << UInt64(index * 8)
                }
            }
            return lanes
        }
        (self.plane0, self.plane1, self.plane2, self.plane3) = (lanes(0), lanes(1), lanes(2), lanes(3))
        (self.plane4, self.plane5, self.plane6, self.plane7) = (lanes(4), lanes(5), lanes(6), lanes(7))
        self.transposeBits()
        self.transposeBytes()
    }

    var firstWord: UInt64 {
        var blocks = self
        blocks.transposeBytes()
        blocks.transposeBits()
        return blocks.plane0[0]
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
        self.write(to: &words)
        for index in bytes.indices {
            bytes[index] = UInt8(truncatingIfNeeded: words[index / 8] >> UInt64(index % 8 * 8))
        }
    }

    @inline(never)
    static func ^= (left: inout BitSlicedBlocks, right: BitSlicedBlocks) {
        left.plane0 ^= right.plane0
        left.plane1 ^= right.plane1
        left.plane2 ^= right.plane2
        left.plane3 ^= right.plane3
        left.plane4 ^= right.plane4
        left.plane5 ^= right.plane5
        left.plane6 ^= right.plane6
        left.plane7 ^= right.plane7
    }

    @inline(__always)
    private mutating func forEachPlane(_ body: (Lanes) -> Lanes) {
        self.plane0 = body(self.plane0)
        self.plane1 = body(self.plane1)
        self.plane2 = body(self.plane2)
        self.plane3 = body(self.plane3)
        self.plane4 = body(self.plane4)
        self.plane5 = body(self.plane5)
        self.plane6 = body(self.plane6)
        self.plane7 = body(self.plane7)
    }

    private mutating func transposeBits() {
        self.forEachPlane { lanes in
            var lanes = lanes
            var swapped = (lanes ^ (lanes &>> 7)) & 0x00aa_00aa_00aa_00aa
            lanes ^= swapped ^ (swapped &<< 7)
            swapped = (lanes ^ (lanes &>> 14)) & 0x0000_cccc_0000_cccc
            lanes ^= swapped ^ (swapped &<< 14)
            swapped = (lanes ^ (lanes &>> 28)) & 0x0000_0000_f0f0_f0f0
            return lanes ^ swapped ^ (swapped &<< 28)
        }
    }

    private mutating func transposeBytes() {
        @inline(__always) func exchange(_ low: inout Lanes, _ high: inout Lanes, _ shift: UInt64, _ mask: UInt64) {
            let swapped = ((low &>> shift) ^ high) & mask
            high ^= swapped
            low ^= swapped &<< shift
        }
        exchange(&self.plane0, &self.plane4, 32, 0x0000_0000_ffff_ffff)
        exchange(&self.plane1, &self.plane5, 32, 0x0000_0000_ffff_ffff)
        exchange(&self.plane2, &self.plane6, 32, 0x0000_0000_ffff_ffff)
        exchange(&self.plane3, &self.plane7, 32, 0x0000_0000_ffff_ffff)
        exchange(&self.plane0, &self.plane2, 16, 0x0000_ffff_0000_ffff)
        exchange(&self.plane1, &self.plane3, 16, 0x0000_ffff_0000_ffff)
        exchange(&self.plane4, &self.plane6, 16, 0x0000_ffff_0000_ffff)
        exchange(&self.plane5, &self.plane7, 16, 0x0000_ffff_0000_ffff)
        exchange(&self.plane0, &self.plane1, 8, 0x00ff_00ff_00ff_00ff)
        exchange(&self.plane2, &self.plane3, 8, 0x00ff_00ff_00ff_00ff)
        exchange(&self.plane4, &self.plane5, 8, 0x00ff_00ff_00ff_00ff)
        exchange(&self.plane6, &self.plane7, 8, 0x00ff_00ff_00ff_00ff)
    }

    @inline(never)
    mutating func shiftRows() {
        @inline(__always) func shifted(_ lanes: Lanes) -> Lanes {
            let odd = (lanes ^ (lanes &>> 4)) & 0x0a0a_0a0a_0a0a_0a0a
            let halfway = lanes ^ odd ^ (odd &<< 4)
            let swapped = (halfway ^ (halfway &>> 8)) & 0x006c_006c_006c_006c
            return halfway ^ swapped ^ (swapped &<< 8)
        }
        self.plane0 = shifted(self.plane0)
        self.plane1 = shifted(self.plane1)
        self.plane2 = shifted(self.plane2)
        self.plane3 = shifted(self.plane3)
        self.plane4 = shifted(self.plane4)
        self.plane5 = shifted(self.plane5)
        self.plane6 = shifted(self.plane6)
        self.plane7 = shifted(self.plane7)
    }

    mutating func mixColumns() {
        self = BitSlicedBlocks(ColumnSums(self))
    }

    private struct ColumnSums {
        typealias Pair = (sum: Lanes, rest: Lanes)

        let plane0, plane1, plane2, plane3, plane4, plane5, plane6, plane7: Pair

        @inline(never)
        init(_ blocks: BitSlicedBlocks) {
            @inline(__always) func pair(_ lanes: Lanes) -> Pair {
                let last: Lanes = (lanes & 0x1111_1111_1111_1111) &<< 3
                let next: Lanes = ((lanes &>> 1) & 0x7777_7777_7777_7777) | last
                let sum = lanes ^ next
                let lower: Lanes = (sum & 0x3333_3333_3333_3333) &<< 2
                let opposite: Lanes = ((sum &>> 2) & 0x3333_3333_3333_3333) | lower
                return (sum, next ^ opposite)
            }
            self.plane0 = pair(blocks.plane0)
            self.plane1 = pair(blocks.plane1)
            self.plane2 = pair(blocks.plane2)
            self.plane3 = pair(blocks.plane3)
            self.plane4 = pair(blocks.plane4)
            self.plane5 = pair(blocks.plane5)
            self.plane6 = pair(blocks.plane6)
            self.plane7 = pair(blocks.plane7)
        }
    }

    @inline(never)
    private init(_ columns: ColumnSums) {
        let high = columns.plane7.sum
        self.plane0 = columns.plane0.rest ^ high
        self.plane1 = columns.plane1.rest ^ columns.plane0.sum ^ high
        self.plane2 = columns.plane2.rest ^ columns.plane1.sum
        self.plane3 = columns.plane3.rest ^ columns.plane2.sum ^ high
        self.plane4 = columns.plane4.rest ^ columns.plane3.sum ^ high
        self.plane5 = columns.plane5.rest ^ columns.plane4.sum
        self.plane6 = columns.plane6.rest ^ columns.plane5.sum
        self.plane7 = columns.plane7.rest ^ columns.plane6.sum
    }

    mutating func invertRowShift() {
        for _ in 0 ..< 3 { self.shiftRows() }
    }

    mutating func invertColumnMix() {
        for _ in 0 ..< 3 { self.mixColumns() }
    }

    mutating func invertSubstitution() {
        self.invertAffineTransform()
        self.substituteBytes()
        self.invertAffineTransform()
    }

    @inline(never)
    private mutating func invertAffineTransform() {
        let blocks = self
        self.plane0 = ~(blocks.plane2 ^ blocks.plane5 ^ blocks.plane7)
        self.plane1 = blocks.plane3 ^ blocks.plane6 ^ blocks.plane0
        self.plane2 = ~(blocks.plane4 ^ blocks.plane7 ^ blocks.plane1)
        self.plane3 = blocks.plane5 ^ blocks.plane0 ^ blocks.plane2
        self.plane4 = blocks.plane6 ^ blocks.plane1 ^ blocks.plane3
        self.plane5 = blocks.plane7 ^ blocks.plane2 ^ blocks.plane4
        self.plane6 = blocks.plane0 ^ blocks.plane3 ^ blocks.plane5
        self.plane7 = blocks.plane1 ^ blocks.plane4 ^ blocks.plane6
    }

    mutating func substituteBytes() {
        let inputs = SubstitutionInputs(self)
        self = BitSlicedBlocks(inputs, inverted: SubstitutionInverse(inputs))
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

        self.plane7 = t59 ^ t63
        self.plane6 = t64 ^ ~s3
        self.plane5 = z16 ^ z17 ^ ~(t64 ^ t65)
        self.plane4 = s3
        self.plane3 = z2 ^ z5 ^ t66
        self.plane2 = z10 ^ z11 ^ t65
        self.plane1 = z12 ^ t48 ^ ~t62
        self.plane0 = t48 ^ ~(t46 ^ t57)
    }

    private struct SubstitutionInputs {
        let x7, y1, y2, y3, y4, y5, y6, y7, y8, y9, y10, y11, y12, y13, y14, y15, y16, y17, y18, y19, y20, y21: Lanes

        @inline(never)
        init(_ blocks: BitSlicedBlocks) {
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

public final class AES256 {
    public static let keyLength = 32
    public static let blockLength = 16

    private static let rounds = 14
    private var roundKeys: [BitSlicedBlocks]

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
        self.roundKeys = (0 ... AES256.rounds).map { BitSlicedBlocks(repeating: schedule[$0 * 2], schedule[$0 * 2 + 1]) }
        AES256.wipe(&schedule)
    }

    deinit {
        self.wipe()
    }

    public static func applyCounterMode(key: [UInt8], counter: [UInt8], input: [UInt8], count: Int, output: inout [UInt8]) -> Bool {
        guard key.count == keyLength, counter.count == blockLength, count >= 0, count <= input.count, count <= output.count else {
            return false
        }
        AES256(key: key).applyCounterMode(counter: counter, input: count == input.count ? input : Array(input[0 ..< count]), output: &output)
        return true
    }

    public func applyCounterMode(counter: [UInt8], input: [UInt8], output: inout [UInt8]) {
        precondition(counter.count == AES256.blockLength)
        precondition(output.count >= input.count)
        let head = AES256.word(counter, at: 0), tail = AES256.word(counter, at: 8).byteSwapped
        var keystream = [UInt64](repeating: 0, count: BitSlicedBlocks.wordCount)
        defer {
            AES256.wipe(&keystream)
        }
        let length = input.count
        for start in stride(from: 0, to: length, by: BitSlicedBlocks.byteCount) {
            var blocks = BitSlicedBlocks(counterHead: head, tail: tail &+ UInt64(start / AES256.blockLength))
            self.encrypt(&blocks)
            blocks.write(to: &keystream)
            let whole = min(BitSlicedBlocks.byteCount, length - start) / 8
            for index in 0 ..< whole {
                AES256.combine(input, keystream[index], at: start + index * 8, into: &output)
            }
            for place in start + whole * 8 ..< min(start + BitSlicedBlocks.byteCount, length) {
                output[place] = input[place] ^ UInt8(truncatingIfNeeded: keystream[whole] >> UInt64(place % 8 * 8))
            }
        }
    }

    public func encryptChain(_ input: [UInt8], vector: [UInt8]) -> [UInt8]? {
        guard vector.count == AES256.blockLength, input.count % AES256.blockLength == 0 else {
            return nil
        }
        var output = [UInt8]()
        output.reserveCapacity(input.count)
        var chained = vector
        for start in stride(from: 0, to: input.count, by: AES256.blockLength) {
            for index in 0 ..< AES256.blockLength {
                chained[index] ^= input[start + index]
            }
            var batch = chained + [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount - AES256.blockLength)
            var blocks = BitSlicedBlocks(bytes: batch)
            self.encrypt(&blocks)
            blocks.write(to: &batch)
            chained = Array(batch[0 ..< AES256.blockLength])
            output += chained
        }
        return output
    }

    public func decryptChain(_ input: [UInt8], vector: [UInt8]) -> [UInt8]? {
        guard vector.count == AES256.blockLength, input.count % AES256.blockLength == 0 else {
            return nil
        }
        let previous = vector + input
        var output = [UInt8]()
        output.reserveCapacity(input.count)
        for start in stride(from: 0, to: input.count, by: BitSlicedBlocks.byteCount) {
            let count = min(BitSlicedBlocks.byteCount, input.count - start)
            var batch = Array(input[start ..< start + count]) + [UInt8](repeating: 0, count: BitSlicedBlocks.byteCount - count)
            var blocks = BitSlicedBlocks(bytes: batch)
            self.decrypt(&blocks)
            blocks.write(to: &batch)
            for index in 0 ..< count {
                output.append(batch[index] ^ previous[start + index])
            }
        }
        return output
    }

    private func decrypt(_ blocks: inout BitSlicedBlocks) {
        blocks ^= self.roundKeys[AES256.rounds]
        for round in (0 ..< AES256.rounds).reversed() {
            blocks.invertRowShift()
            blocks.invertSubstitution()
            blocks ^= self.roundKeys[round]
            if round > 0 {
                blocks.invertColumnMix()
            }
        }
    }

    @inline(__always)
    private static func combine(_ input: [UInt8], _ word: UInt64, at place: Int, into output: inout [UInt8]) {
        output[place] = input[place] ^ UInt8(truncatingIfNeeded: word)
        output[place + 1] = input[place + 1] ^ UInt8(truncatingIfNeeded: word >> 8)
        output[place + 2] = input[place + 2] ^ UInt8(truncatingIfNeeded: word >> 16)
        output[place + 3] = input[place + 3] ^ UInt8(truncatingIfNeeded: word >> 24)
        output[place + 4] = input[place + 4] ^ UInt8(truncatingIfNeeded: word >> 32)
        output[place + 5] = input[place + 5] ^ UInt8(truncatingIfNeeded: word >> 40)
        output[place + 6] = input[place + 6] ^ UInt8(truncatingIfNeeded: word >> 48)
        output[place + 7] = input[place + 7] ^ UInt8(truncatingIfNeeded: word >> 56)
    }

    private func encrypt(_ blocks: inout BitSlicedBlocks) {
        let roundKeys = self.roundKeys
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

    private static func word(_ bytes: [UInt8], at start: Int) -> UInt64 {
        var word: UInt64 = 0
        for index in (start ..< start + 8).reversed() {
            word = word << 8 | UInt64(bytes[index])
        }
        return word
    }

    private static func substitute(_ word: UInt64) -> UInt64 {
        var blocks = BitSlicedBlocks(firstWord: word)
        blocks.substituteBytes()
        return blocks.firstWord & 0xffff_ffff
    }

    @inline(never)
    private static func wipe(_ words: inout [UInt64]) {
        for index in words.indices {
            words[index] = 0
        }
    }

    @inline(never)
    private func wipe() {
        for index in self.roundKeys.indices {
            self.roundKeys[index] = BitSlicedBlocks()
        }
    }
}
