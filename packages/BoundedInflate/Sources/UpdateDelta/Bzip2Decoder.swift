public struct Bzip2Decoder {
    public enum Failure: Error {
        case damaged
        case truncated
    }

    private static let blockMagic: UInt64 = 0x314159265359
    private static let endMagic: UInt64 = 0x177245385090
    private static let groupLength = 50
    private static let maximumSelectors = 18002
    private static let maximumCodeLength = 20

    private var bits: BitReader
    private var blockCapacity = 0
    private var expectedCRC: UInt32 = 0
    private var streamCRC: UInt32 = 0
    private var blockCRC = BlockCRC()
    private var links: [UInt32] = []
    private var starts = [Int](repeating: 0, count: 257)
    private var codes: [HuffmanCode] = []
    private var selectors: [UInt8] = []
    private var position: UInt32 = 0
    private var remaining = 0
    private var last: UInt8 = 0
    private var sameBytes = 0
    private var pendingRun = 0
    private var blockIsOpen = false
    public private(set) var isAtEnd = false

    public init(_ bytes: [UInt8], in range: Range<Int>) throws {
        bits = BitReader(bytes, in: range)
        guard try bits.read(24) == 0x425A68 else { throw Failure.damaged }
        let level = Int(try bits.read(8)) - 0x30
        guard (1 ... 9).contains(level) else { throw Failure.damaged }
        blockCapacity = level * 100_000
    }

    public mutating func read(into output: inout [UInt8], at start: Int, count: Int) throws {
        guard start >= 0, count >= 0, count <= output.count - start else { throw Failure.damaged }
        var offset = start
        let end = start + count
        while offset < end {
            if !blockIsOpen { try openBlock() }
            guard blockIsOpen else { throw Failure.truncated }
            let written = expand(into: &output, from: offset, to: end)
            blockCRC.update(output, from: offset, to: written)
            offset = written
            if remaining == 0, pendingRun == 0 { try closeBlock() }
        }
    }

    public mutating func finish() throws {
        if !blockIsOpen, !isAtEnd { try openBlock() }
        guard isAtEnd else { throw Failure.damaged }
    }

    private mutating func expand(into output: inout [UInt8], from start: Int, to end: Int) -> Int {
        var offset = start
        var position = position, remaining = remaining, last = last, sameBytes = sameBytes
        if pendingRun > 0 {
            let count = min(pendingRun, end - offset)
            for index in offset ..< offset + count { output[index] = last }
            offset += count
            pendingRun -= count
        }
        while offset < end, remaining > 0 {
            let link = links[Int(position)]
            let byte = UInt8(truncatingIfNeeded: link)
            position = link >> 8
            remaining -= 1
            if sameBytes == 4 {
                sameBytes = 0
                let count = min(Int(byte), end - offset)
                for index in offset ..< offset + count { output[index] = last }
                offset += count
                pendingRun = Int(byte) - count
                continue
            }
            sameBytes = byte == last ? sameBytes + 1 : 1
            last = byte
            output[offset] = byte
            offset += 1
        }
        if remaining > 0, sameBytes == 4, links[Int(position)] & 0xFF == 0 {
            position = links[Int(position)] >> 8
            remaining -= 1
            sameBytes = 0
        }
        (self.position, self.remaining, self.last, self.sameBytes) = (position, remaining, last, sameBytes)
        return offset
    }

    private mutating func openBlock() throws {
        guard !isAtEnd else { return }
        let magic = UInt64(try bits.read(24)) << 24 | UInt64(try bits.read(24))
        expectedCRC = try bits.read(32)
        if magic == Self.endMagic {
            guard expectedCRC == streamCRC else { throw Failure.damaged }
            isAtEnd = true
            return
        }
        guard magic == Self.blockMagic, try bits.read(1) == 0 else { throw Failure.damaged }
        let origin = Int(try bits.read(24))
        let symbols = try readSymbols()
        try readSelectors()
        for index in codes.indices { try codes[index].read(from: &bits, symbols: symbols.count + 2) }
        let count = try readBlock(symbols)
        guard origin < count else { throw Failure.damaged }
        link(count)
        position = links[origin] >> 8
        remaining = count
        sameBytes = 0
        pendingRun = 0
        blockCRC = BlockCRC()
        blockIsOpen = true
    }

    private mutating func closeBlock() throws {
        guard blockCRC.value == expectedCRC else { throw Failure.damaged }
        streamCRC = (streamCRC << 1 | streamCRC >> 31) ^ expectedCRC
        blockIsOpen = false
        try openBlock()
    }

    private mutating func readSymbols() throws -> [UInt8] {
        let used = try bits.read(16)
        var symbols: [UInt8] = []
        for high in 0 ..< 16 where used & (0x8000 >> high) != 0 {
            let row = try bits.read(16)
            for low in 0 ..< 16 where row & (0x8000 >> low) != 0 { symbols.append(UInt8(high * 16 + low)) }
        }
        guard !symbols.isEmpty else { throw Failure.damaged }
        return symbols
    }

    private mutating func readSelectors() throws {
        let groups = Int(try bits.read(3)), count = Int(try bits.read(15))
        guard (2 ... 6).contains(groups), count > 0 else { throw Failure.damaged }
        if codes.count != groups { codes = Array(repeating: HuffmanCode(), count: groups) }
        var order = (0 ..< 6).map(UInt8.init)
        selectors.removeAll(keepingCapacity: true)
        for index in 0 ..< count {
            var place = 0
            while try bits.read(1) == 1 {
                place += 1
                guard place < groups else { throw Failure.damaged }
            }
            let group = order.remove(at: place)
            order.insert(group, at: 0)
            if index < Self.maximumSelectors { selectors.append(group) }
        }
    }

    private mutating func readBlock(_ symbols: [UInt8]) throws -> Int {
        if links.count < blockCapacity { links = Array(repeating: 0, count: blockCapacity) }
        var bits = bits
        defer { self.bits = bits }
        var order = RecentBytes(symbols)
        var counts = [Int](repeating: 0, count: 256)
        let endSymbol = symbols.count + 1, capacity = blockCapacity
        var written = 0, run = 0, weight = 1
        for selector in selectors {
            let code = codes[Int(selector)]
            for _ in 0 ..< Self.groupLength {
                let symbol = try code.next(&bits)
                if symbol <= 1 {
                    guard weight <= 1 << 21 else { throw Failure.damaged }
                    run += weight << symbol
                    weight <<= 1
                    continue
                }
                if run > 0 {
                    guard run <= capacity - written else { throw Failure.damaged }
                    let byte = order.first
                    counts[Int(byte)] += run
                    for index in written ..< written + run { links[index] = UInt32(byte) }
                    written += run
                    (run, weight) = (0, 1)
                }
                if symbol == endSymbol {
                    for index in 0 ..< 256 { starts[index + 1] = starts[index] + counts[index] }
                    return written
                }
                guard written < capacity else { throw Failure.damaged }
                let byte = order.take(symbol - 1)
                counts[Int(byte)] += 1
                links[written] = UInt32(byte)
                written += 1
            }
        }
        throw Failure.damaged
    }

    private mutating func link(_ count: Int) {
        var next = starts
        for index in 0 ..< count {
            let byte = Int(links[index] & 0xFF)
            let place = next[byte]
            next[byte] = place + 1
            links[place] |= UInt32(index) << 8
        }
    }
}

struct RecentBytes {
    private var words = [UInt64](repeating: 0, count: 32)

    init(_ bytes: [UInt8]) {
        for (index, byte) in bytes.enumerated() { words[index >> 3] |= UInt64(byte) << ((index & 7) * 8) }
    }

    var first: UInt8 { UInt8(truncatingIfNeeded: words[0]) }

    @inline(__always)
    mutating func take(_ place: Int) -> UInt8 {
        let word = place >> 3, shift = UInt64(place & 7) &* 8
        let byte = words[word] >> shift & 0xFF
        var carry = byte
        for index in 0 ..< word {
            let value = words[index]
            words[index] = value << 8 | carry
            carry = value >> 56
        }
        let value = words[word], below: UInt64 = 1 << shift &- 1
        words[word] = value & ~(below << 8 | 0xFF) | (value & below) << 8 | carry
        return UInt8(truncatingIfNeeded: byte)
    }
}

struct BitReader {
    private let bytes: [UInt8]
    private var offset: Int
    private let end: Int
    private(set) var buffer: UInt64 = 0
    private(set) var available = 0

    init(_ bytes: [UInt8], in range: Range<Int>) {
        self.bytes = bytes
        let range = range.clamped(to: 0 ..< bytes.count)
        offset = range.lowerBound
        end = range.upperBound
    }

    @inline(__always)
    mutating func fill() {
        while available <= 56, offset < end {
            buffer |= UInt64(bytes[offset]) << (56 - available)
            offset += 1
            available += 8
        }
    }

    @inline(__always)
    mutating func skip(_ count: Int) throws {
        guard count <= available else { throw Bzip2Decoder.Failure.truncated }
        buffer <<= count
        available -= count
    }

    @inline(__always)
    mutating func read(_ count: Int) throws -> UInt32 {
        if available < count { fill() }
        let value = UInt32(truncatingIfNeeded: buffer >> (64 - count))
        try skip(count)
        return value
    }
}

struct HuffmanCode {
    private static let tableBits = 11
    private static let maximumLength = 20
    private var table = [UInt16](repeating: 0, count: 1 << 11)
    private var limits = [UInt32](repeating: 0, count: 22)
    private var bases = [Int](repeating: 0, count: 22)
    private var symbols: [UInt16] = []

    mutating func read(from bits: inout BitReader, symbols count: Int) throws {
        var lengths = [Int](repeating: 0, count: count)
        var length = Int(try bits.read(5))
        for index in 0 ..< count {
            while true {
                guard (1 ... Self.maximumLength).contains(length) else { throw Bzip2Decoder.Failure.damaged }
                guard try bits.read(1) == 1 else { break }
                length += try bits.read(1) == 0 ? 1 : -1
            }
            lengths[index] = length
        }
        try build(lengths)
    }

    private mutating func build(_ lengths: [Int]) throws {
        symbols.removeAll(keepingCapacity: true)
        for index in table.indices { table[index] = 0 }
        var code: UInt32 = 0
        for length in 1 ... Self.maximumLength {
            code <<= 1
            bases[length] = symbols.count - Int(code)
            for (symbol, own) in lengths.enumerated() where own == length {
                guard code < 1 << length else { throw Bzip2Decoder.Failure.damaged }
                symbols.append(UInt16(symbol))
                if length <= Self.tableBits {
                    let first = Int(code) << (Self.tableBits - length)
                    for index in first ..< first + 1 << (Self.tableBits - length) { table[index] = UInt16(symbol << 5 | length) }
                }
                code += 1
            }
            limits[length] = code << (Self.maximumLength - length)
        }
    }

    @inline(__always)
    func next(_ bits: inout BitReader) throws -> Int {
        if bits.available < Self.maximumLength { bits.fill() }
        let entry = Int(table[Int(bits.buffer >> (64 - Self.tableBits))])
        if entry != 0 {
            try bits.skip(entry & 31)
            return entry >> 5
        }
        let code = UInt32(bits.buffer >> (64 - Self.maximumLength))
        for length in Self.tableBits + 1 ... Self.maximumLength where code < limits[length] {
            try bits.skip(length)
            return Int(symbols[bases[length] + Int(code >> (Self.maximumLength - length))])
        }
        throw Bzip2Decoder.Failure.damaged
    }
}

struct BlockCRC {
    private static let tables: [UInt32] = {
        var tables = [UInt32](repeating: 0, count: 8 * 256)
        for index in 0 ..< 256 {
            var value = UInt32(index) << 24
            for _ in 0 ..< 8 { value = value & 0x8000_0000 == 0 ? value << 1 : value << 1 ^ 0x04C1_1DB7 }
            tables[index] = value
        }
        for index in 256 ..< tables.count {
            let value = tables[index - 256]
            tables[index] = value << 8 ^ tables[Int(value >> 24)]
        }
        return tables
    }()

    private var state = UInt32.max
    var value: UInt32 { ~state }

    mutating func update(_ bytes: [UInt8], from start: Int, to end: Int) {
        let tables = Self.tables
        var state = state, offset = start
        while end - offset >= 8 {
            let high = state ^ (UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3]))
            let upper = tables[1792 + Int(high >> 24)] ^ tables[1536 + Int(high >> 16 & 255)] ^ tables[1280 + Int(high >> 8 & 255)] ^ tables[1024 + Int(high & 255)]
            let lower = tables[768 + Int(bytes[offset + 4])] ^ tables[512 + Int(bytes[offset + 5])] ^ tables[256 + Int(bytes[offset + 6])] ^ tables[Int(bytes[offset + 7])]
            state = upper ^ lower
            offset += 8
        }
        while offset < end {
            state = state << 8 ^ tables[Int(state >> 24) ^ Int(bytes[offset])]
            offset += 1
        }
        self.state = state
    }
}
