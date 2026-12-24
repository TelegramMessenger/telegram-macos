public enum Argon2id {
    static let syncPoints = 4
    private static let version: UInt32 = 0x13
    private static let type: UInt32 = 2

    public static func hash(password: [UInt8], salt: [UInt8], secret: [UInt8], associatedData: [UInt8],
                            memoryKiB: UInt32, iterations: UInt32, lanes: UInt32, length: UInt32) -> [UInt8]? {
        guard salt.count >= 8, length >= 4, iterations > 0, 1 ... 0xff_ffff ~= lanes, memoryKiB / 8 >= lanes else { return nil }
        var input = [lanes, length, memoryKiB, iterations, version, type].map(littleEndian)
        for part in [password, salt, secret, associatedData] {
            guard let count = UInt32(exactly: part.count) else { return nil }
            input += [littleEndian(count), part]
        }
        var seed = Blake2b.hash(input, length: Blake2b.maximumLength)
        defer { wipeMemory(&seed) }
        var memory = Argon2Memory(blocks: Int(memoryKiB), passes: Int(iterations), lanes: Int(lanes)) { lane, index in
            expand([seed, littleEndian(UInt32(index)), littleEndian(UInt32(lane))], length: Argon2Block.byteCount)
        }
        defer { memory.wipe() }
        var last = memory.fill().bytes
        defer { wipeMemory(&last) }
        return expand([last], length: Int(length))
    }

    static func expand(_ input: [[UInt8]], length: Int) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(length)
        var part = Blake2b.hash([littleEndian(UInt32(length))] + input, length: min(length, Blake2b.maximumLength))
        defer { wipeMemory(&part) }
        while length - output.count > Blake2b.maximumLength {
            output += part.prefix(Blake2b.maximumLength / 2)
            let next = Blake2b.hash([part], length: min(length - output.count, Blake2b.maximumLength))
            wipeMemory(&part)
            part = next
        }
        output += part
        return output
    }

    private static func littleEndian(_ value: UInt32) -> [UInt8] {
        stride(from: UInt32(0), to: 32, by: 8).map { UInt8(truncatingIfNeeded: value >> $0) }
    }
}

private struct Argon2Memory {
    private let passes: Int, lanes: Int, segment: Int
    private var blocks: ContiguousArray<Argon2Block>

    private var width: Int { segment * Argon2id.syncPoints }

    init(blocks count: Int, passes: Int, lanes: Int, first: (_ lane: Int, _ index: Int) -> [UInt8]) {
        (self.passes, self.lanes, segment) = (passes, lanes, count / (Argon2id.syncPoints * lanes))
        blocks = ContiguousArray(repeating: Argon2Block(), count: segment * Argon2id.syncPoints * lanes)
        for lane in 0 ..< lanes {
            for index in 0 ..< 2 {
                var bytes = first(lane, index)
                blocks[lane * width + index] = Argon2Block(bytes)
                wipeMemory(&bytes)
            }
        }
    }

    mutating func fill() -> Argon2Block {
        for pass in 0 ..< passes {
            for slice in 0 ..< Argon2id.syncPoints {
                for lane in 0 ..< lanes { fillSegment(pass: pass, slice: slice, lane: lane) }
            }
        }
        return (1 ... lanes).reduce(Argon2Block()) { $0 ^ blocks[$1 * width - 1] }
    }

    mutating func wipe() { wipeMemory(&blocks) }

    private mutating func fillSegment(pass: Int, slice: Int, lane: Int) {
        let isStart = pass == 0 && slice == 0, isIndependent = pass == 0 && slice < Argon2id.syncPoints / 2
        var input = Argon2Block(), addresses: [UInt64] = []
        for (index, value) in [pass, lane, slice, blocks.count, passes, 2].enumerated() { input[index] = UInt64(value) }
        for index in (isStart ? 2 : 0) ..< segment {
            let current = slice * segment + index
            let previous = lane * width + (current == 0 ? width : current) - 1
            if isIndependent, addresses.isEmpty || index % Argon2Block.wordCount == 0 {
                input[6] += 1
                addresses = input.mixed(with: Argon2Block()).mixed(with: Argon2Block()).words
            }
            let random = isIndependent ? addresses[index % Argon2Block.wordCount] : blocks[previous].first
            let other = isStart ? lane : Int(truncatingIfNeeded: (random >> 32) % UInt64(lanes))
            let finished = pass == 0 ? current - index : width - segment
            let candidates = other == lane ? finished + index - 1 : index == 0 ? finished - 1 : finished
            let position = random & 0xffff_ffff
            let distance = Int(truncatingIfNeeded: (UInt64(candidates) * ((position * position) >> 32)) >> 32)
            let oldest = pass == 0 ? 0 : (slice + 1) * segment
            let reference = other * width + (oldest + candidates - 1 - distance) % width
            let mixed = blocks[previous].mixed(with: blocks[reference])
            blocks[lane * width + current] = pass == 0 ? mixed : blocks[lane * width + current] ^ mixed
        }
    }
}
