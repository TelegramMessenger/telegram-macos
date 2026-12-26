import Foundation

public enum BoundedInflate {
    public enum Format {
        case automatic
        case gzip
        case zlib
        case raw
    }

    public static let maximumInputSize = 16 * 1024 * 1024
    public static let maximumOutputSize = 32 * 1024 * 1024

    public static func decompress(_ data: Data, format: Format = .automatic, maximumOutputSize limit: Int) -> Data? {
        guard !data.isEmpty, data.count <= maximumInputSize, limit >= 0, limit <= maximumOutputSize else {
            return nil
        }
        return decompress(Array(data), in: 0 ..< data.count, format: format, maximumOutputSize: limit).map { Data($0) }
    }

    public static func decompress(_ bytes: [UInt8], in range: Range<Int>, format: Format = .automatic, maximumOutputSize limit: Int, allowsTrailingBytes: Bool = false, keepsPartialOutput: Bool = false) -> [UInt8]? {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= bytes.count, limit >= 0 else { return nil }
        var decoder = Decoder(bytes: bytes, range: range, limit: limit)
        if let output = try? decoder.decode(format: format, allowsTrailingBytes: allowsTrailingBytes) { return output }
        return keepsPartialOutput ? decoder.partialOutput() : nil
    }

    public static func crc32<Bytes: RandomAccessCollection>(_ bytes: Bytes, in range: Range<Int>) -> UInt32 where Bytes.Element == UInt8, Bytes.Index == Int {
        precondition(range.lowerBound >= bytes.startIndex && range.upperBound <= bytes.endIndex)
        return Decoder.crc(bytes, in: range)
    }

    public static func crc32(_ data: Data) -> UInt32 {
        Decoder.crc(data, in: data.startIndex ..< data.endIndex)
    }

    private enum Failure: Error {
        case invalid
    }

    private enum Entry {
        static let literal: UInt32 = 1 << 5
        static let end: UInt32 = 1 << 6
        static let invalid: UInt32 = 1 << 7

        static let codes = (0 ..< 19).map { UInt32($0) << 16 | literal }
        static let literals = (0 ..< 256).map { UInt32($0) << 16 | literal } + [end]
            + bases([3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258],
                    extras: [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0], count: 31)
        static let distances = bases([1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577],
                                     extras: [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13], count: 32)

        private static func bases(_ bases: [UInt32], extras: [UInt32], count: Int) -> [UInt32] {
            zip(bases, extras).map { $0 << 16 | $1 << 8 } + Array(repeating: invalid, count: count - bases.count)
        }
    }

    private struct Huffman {
        private static let noTable: ContiguousArray<UInt32> = [0]
        private let counts: [Int]
        private let symbols: [Int]
        private let entries: [UInt32]
        private let maximumLength: Int
        private let tableBits: Int
        private var readsBeforeTable = 64
        private(set) var table = Self.noTable

        init(_ lengths: [Int], entries: [UInt32], complete: Bool = false) throws {
            var counts = [Int](repeating: 0, count: 16)
            for length in lengths {
                guard (0 ... 15).contains(length) else { throw Failure.invalid }
                counts[length] += 1
            }
            var remaining = 1
            var maximumLength = 0
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1 ... 15 {
                remaining = remaining * 2 - counts[length]
                guard remaining >= 0 else { throw Failure.invalid }
                if counts[length] != 0 { maximumLength = length }
                if length < 15 { offsets[length + 1] = offsets[length] + counts[length] }
            }
            guard remaining == 0 || (!complete && maximumLength <= 1) else { throw Failure.invalid }
            var symbols = [Int](repeating: 0, count: lengths.count - counts[0])
            for symbol in 0 ..< lengths.count where lengths[symbol] != 0 {
                symbols[offsets[lengths[symbol]]] = symbol
                offsets[lengths[symbol]] += 1
            }
            self.counts = counts
            self.symbols = symbols
            self.entries = entries
            self.maximumLength = maximumLength
            tableBits = min(maximumLength, 10, Int.bitWidth - symbols.count.leadingZeroBitCount + 2)
        }

        static func fixed(_ lengths: [Int], entries: [UInt32]) -> Huffman {
            var tree = try! Huffman(lengths, entries: entries)
            tree.makeTable()
            return tree
        }

        @inline(never)
        mutating func longEntry(_ buffered: UInt64) throws -> UInt32 {
            readsBeforeTable -= 1
            if readsBeforeTable == 0 { makeTable() }
            var bits = buffered
            var code = 0
            var first = 0
            var index = 0
            for length in 1 ..< maximumLength + 1 {
                code |= Int(truncatingIfNeeded: bits & 1)
                bits = bits &>> 1
                let count = counts[length]
                if code < first + count { return entries[symbols[index + code - first]] | UInt32(length) }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Failure.invalid
        }

        private mutating func makeTable() {
            var table = ContiguousArray<UInt32>(repeating: 0, count: 1 << tableBits)
            var reversed = 0
            var index = 0
            for length in 1 ..< tableBits + 1 {
                for _ in 0 ..< counts[length] {
                    let entry = entries[symbols[index]] | UInt32(length)
                    var slot = reversed
                    while slot < table.count {
                        table[slot] = entry
                        slot += 1 << length
                    }
                    var carry = 1 << (length - 1)
                    while reversed & carry != 0 { carry >>= 1 }
                    reversed = (reversed & (carry - 1)) | carry
                    index += 1
                }
            }
            self.table = table
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        let start: Int
        let end: Int
        var offset: Int
        private var buffered: UInt64 = 0
        private(set) var available = 0

        init(bytes: [UInt8], range: Range<Int>) {
            self.bytes = bytes
            (start, end, offset) = (range.lowerBound, range.upperBound, range.lowerBound)
        }

        mutating func byte() throws -> UInt8 {
            guard offset < end else { throw Failure.invalid }
            let value = bytes[offset]
            offset += 1
            return value
        }

        @inline(__always)
        mutating func fill() throws {
            guard end - offset >= 8 else { return try fillFromEnd() }
            buffered |= eightBytes(bytes, at: offset) &<< UInt64(truncatingIfNeeded: available)
            let count = (63 &- available) &>> 3
            offset &+= count
            available &+= count &* 8
        }

        @inline(never)
        private mutating func fillFromEnd() throws {
            guard available >= 0 else { throw Failure.invalid }
            while offset < end, available <= 56 {
                buffered |= UInt64(bytes[offset]) &<< UInt64(available)
                available += 8
                offset += 1
            }
        }

        @inline(__always)
        mutating func take(_ count: UInt32) -> Int {
            let value = Int(truncatingIfNeeded: buffered & ((1 &<< UInt64(count)) &- 1))
            buffered = buffered &>> UInt64(count)
            available &-= Int(count)
            return value
        }

        @inline(__always)
        mutating func entry(_ tree: inout Huffman) throws -> UInt32 {
            var entry = tree.table[Int(truncatingIfNeeded: buffered) & (tree.table.count - 1)]
            if entry == 0 { entry = try tree.longEntry(buffered) }
            buffered = buffered &>> UInt64(entry & 15)
            available &-= Int(entry & 15)
            return entry
        }

        #if compiler(>=6.2)
        @available(macOS 10.14.4, *)
        @inline(never)
        mutating func copyBlock(into target: inout ContiguousArray<UInt8>, at start: Int, window: Int, literals: ContiguousArray<UInt32>, distances: ContiguousArray<UInt32>) -> Int {
            let source = bytes[..<end]
            let bytes = source.span, literals = literals.span, distances = distances.span
            var output = target.mutableSpan
            let lastOffset = bytes.count - 16, lastWritten = output.count - Decoder.slack
            var offset = offset, buffered = buffered, available = available, written = start
            while offset <= lastOffset, written <= lastWritten {
                buffered |= Self.word(of: bytes, at: offset) &<< UInt64(truncatingIfNeeded: available)
                offset &+= (63 &- available) &>> 3
                available |= 56
                var entry = literals[Int(truncatingIfNeeded: buffered) & (literals.count &- 1)]
                if entry & Entry.literal != 0 {
                    var left = 3
                    while entry & Entry.literal != 0, left > 0 {
                        output[written] = UInt8(truncatingIfNeeded: entry >> 16)
                        written &+= 1
                        left &-= 1
                        buffered = buffered &>> UInt64(entry & 15)
                        available &-= Int(entry & 15)
                        entry = literals[Int(truncatingIfNeeded: buffered) & (literals.count &- 1)]
                    }
                    if left == 0 { continue }
                    buffered |= Self.word(of: bytes, at: offset) &<< UInt64(truncatingIfNeeded: available)
                    offset &+= (63 &- available) &>> 3
                    available |= 56
                }
                guard entry != 0, entry & (Entry.end | Entry.invalid) == 0 else { break }
                var bits = buffered &>> UInt64(entry & 15)
                let lengthBits = entry >> 8 & 31
                let length = Int(entry >> 16) &+ Int(truncatingIfNeeded: bits & ((1 &<< UInt64(lengthBits)) &- 1))
                bits = bits &>> UInt64(lengthBits)
                let used = entry & 15 &+ lengthBits
                entry = distances[Int(truncatingIfNeeded: bits) & (distances.count &- 1)]
                bits = bits &>> UInt64(entry & 15)
                let distanceBits = entry >> 8 & 31
                let distance = Int(entry >> 16) &+ Int(truncatingIfNeeded: bits & ((1 &<< UInt64(distanceBits)) &- 1))
                guard entry != 0, entry & Entry.invalid == 0, distance <= written, distance <= window else { break }
                buffered = bits &>> UInt64(distanceBits)
                available &-= Int(used &+ entry & 15 &+ distanceBits)
                let end = written &+ length
                if distance >= 16 {
                    repeat {
                        let from = written &- distance
                        precondition(from >= 0 && from <= output.count - 16)
                        var chunk = SIMD16<UInt8>()
                        for k in 0 ..< 16 { chunk[k] = output[from + k] }
                        var bytes = output.mutableBytes
                        bytes.storeBytes(of: chunk, toByteOffset: written, as: SIMD16<UInt8>.self)
                        written &+= 16
                    } while written < end
                } else {
                    while written < end {
                        output[written] = output[written &- distance]
                        written &+= 1
                    }
                }
                written = end
            }
            self.offset = offset
            self.buffered = buffered
            self.available = available
            return written
        }

        @available(macOS 10.14.4, *)
        @inline(__always)
        private static func word(of bytes: Span<UInt8>, at index: Int) -> UInt64 {
            precondition(index >= 0 && index <= bytes.count - 8)
            var word: UInt64 = 0
            for k in 0 ..< 8 { word |= UInt64(bytes[index + k]) &<< UInt64(k &* 8) }
            return word
        }
        #endif

        mutating func bits(_ count: UInt32) throws -> Int {
            try fill()
            let value = take(count)
            guard available >= 0 else { throw Failure.invalid }
            return value
        }

        mutating func symbol(_ tree: inout Huffman) throws -> Int {
            try fill()
            let entry = try entry(&tree)
            guard available >= 0 else { throw Failure.invalid }
            return Int(entry >> 16)
        }

        mutating func align() {
            offset -= available / 8
            buffered = 0
            available = 0
        }
    }

    private struct Decoder {
        private static let fixedLiterals = Huffman.fixed(Array(repeating: 8, count: 144) + Array(repeating: 9, count: 112) + Array(repeating: 7, count: 24) + Array(repeating: 8, count: 8), entries: Entry.literals)
        private static let fixedDistances = Huffman.fixed(Array(repeating: 5, count: 32), entries: Entry.distances)
        private static let codeOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        private static let crcTables: [UInt32] = {
            var tables = (UInt32(0) ..< 256).map { index in
                (0 ..< 8).reduce(index) { (value: UInt32, _) -> UInt32 in
                    let next = value >> 1
                    return value & 1 == 0 ? next : next ^ 0xedb88320
                }
            }
            for index in 256 ..< 4096 {
                let value = tables[index - 256]
                tables.append(tables[Int(value & 255)] ^ (value >> 8))
            }
            return tables
        }()

        static let slack = 288
        private let limit: Int
        private var reader: Reader
        private var window = 32768
        private var output: ContiguousArray<UInt8> = []
        private var count = 0

        init(bytes: [UInt8], range: Range<Int>, limit: Int) {
            self.limit = limit
            reader = Reader(bytes: bytes, range: range)
        }

        private mutating func word(_ count: Int, littleEndian: Bool = true) throws -> UInt32 {
            var result: UInt32 = 0
            for index in 0 ..< count {
                let shift = littleEndian ? index * 8 : (count - index - 1) * 8
                result |= UInt32(try reader.byte()) << shift
            }
            return result
        }

        @inline(never)
        private static func grow(_ output: inout ContiguousArray<UInt8>, toHold count: Int, limit: Int) throws {
            guard count <= limit else { throw Failure.invalid }
            let size = min(limit, max(count, output.count * 2, 1024)) + slack
            output.append(contentsOf: repeatElement(0, count: size - output.count))
        }

        private mutating func dynamicTrees() throws -> (Huffman, Huffman) {
            let literals = try reader.bits(5) + 257
            let distances = try reader.bits(5) + 1
            let codeCount = try reader.bits(4) + 4
            guard literals <= 286 else { throw Failure.invalid }
            var codeLengths = [Int](repeating: 0, count: 19)
            for index in 0 ..< codeCount {
                codeLengths[Self.codeOrder[index]] = try reader.bits(3)
            }
            var codes = try Huffman(codeLengths, entries: Entry.codes, complete: true)
            var lengths: [Int] = []
            lengths.reserveCapacity(literals + distances)
            while lengths.count < literals + distances {
                let value = try reader.symbol(&codes)
                if value < 16 {
                    lengths.append(value)
                } else {
                    let repeated: Int
                    let count: Int
                    switch value {
                    case 16:
                        guard let last = lengths.last else { throw Failure.invalid }
                        repeated = last
                        count = try reader.bits(2) + 3
                    case 17:
                        repeated = 0
                        count = try reader.bits(3) + 3
                    case 18:
                        repeated = 0
                        count = try reader.bits(7) + 11
                    default:
                        throw Failure.invalid
                    }
                    guard count <= literals + distances - lengths.count else { throw Failure.invalid }
                    lengths.append(contentsOf: repeatElement(repeated, count: count))
                }
            }
            guard lengths[256] != 0 else { throw Failure.invalid }
            return try (Huffman(Array(lengths[..<literals]), entries: Entry.literals), Huffman(Array(lengths[literals...]), entries: Entry.distances))
        }

        private mutating func compressed(literals: inout Huffman, distances: inout Huffman) throws {
            var literals = literals, distances = distances
            var input = reader
            var output = self.output
            self.output = []
            var written = count, valid = count
            defer {
                reader = input
                self.output = output
                count = valid
            }
            while true {
                #if compiler(>=6.2)
                if #available(macOS 10.14.4, *) {
                    written = input.copyBlock(into: &output, at: written, window: window, literals: literals.table, distances: distances.table)
                }
                #endif
                if input.available >= 0 { valid = written }
                if written > output.count - Self.slack { try Self.grow(&output, toHold: written, limit: limit) }
                try input.fill()
                var entry = try input.entry(&literals)
                if entry & Entry.literal != 0 {
                    output[written] = UInt8(truncatingIfNeeded: entry >> 16)
                    written += 1
                    continue
                }
                if entry & (Entry.end | Entry.invalid) != 0 {
                    guard entry & Entry.end != 0, input.available >= 0 else { throw Failure.invalid }
                    break
                }
                let length = Int(entry >> 16) + input.take(entry >> 8 & 31)
                entry = try input.entry(&distances)
                let distance = Int(entry >> 16) + input.take(entry >> 8 & 31)
                guard entry & Entry.invalid == 0, distance <= written, distance <= window else { throw Failure.invalid }
                for index in written ..< written + length { output[index] = output[index - distance] }
                written += length
            }
        }

        func partialOutput() -> [UInt8] {
            Array(output.prefix(min(count, limit)))
        }

        static func crc<Bytes: RandomAccessCollection>(_ bytes: Bytes, in range: Range<Int>) -> UInt32 where Bytes.Element == UInt8, Bytes.Index == Int {
            let tables = crcTables
            guard tables.count == 4096 else { preconditionFailure() }
            var value: UInt32 = 0xffffffff
            var index = range.lowerBound
            while range.upperBound - index >= 16 {
                let first = eightBytes(bytes, at: index) ^ UInt64(value), second = eightBytes(bytes, at: index + 8)
                value = 0
                for k in 0 ..< 8 {
                    value ^= tables[(15 - k) * 256 + Int(first >> UInt64(k * 8) & 255)] ^ tables[(7 - k) * 256 + Int(second >> UInt64(k * 8) & 255)]
                }
                index += 16
            }
            while index < range.upperBound {
                value = tables[Int((value ^ UInt32(bytes[index])) & 255)] ^ (value >> 8)
                index += 1
            }
            return value ^ 0xffffffff
        }

        private func adler() -> UInt32 {
            var a: UInt32 = 1
            var b: UInt32 = 0
            var index = 0
            while index < count {
                let end = min(count, index + 5552)
                while index < end {
                    a &+= UInt32(output[index])
                    b &+= a
                    index += 1
                }
                a %= 65521
                b %= 65521
            }
            return (b << 16) | a
        }

        mutating func decode(format: Format, allowsTrailingBytes: Bool) throws -> [UInt8] {
            let input = reader.bytes[reader.start ..< reader.end]
            let format = format == .automatic ? (input.starts(with: [0x1f, 0x8b]) ? Format.gzip : .zlib) : format
            var expected = min(limit, input.count * 4)
            switch format {
            case .gzip:
                guard try reader.byte() == 0x1f, try reader.byte() == 0x8b, try reader.byte() == 8 else { throw Failure.invalid }
                let flags = try reader.byte()
                guard flags & 0xe0 == 0 else { throw Failure.invalid }
                for _ in 0 ..< 6 { _ = try reader.byte() }
                if !allowsTrailingBytes {
                    expected = input.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
                    guard expected <= limit else { throw Failure.invalid }
                }
                if flags & 4 != 0 {
                    let size = Int(try word(2))
                    guard size <= reader.end - reader.offset else { throw Failure.invalid }
                    reader.offset += size
                }
                for flag: UInt8 in [8, 16] where flags & flag != 0 {
                    while try reader.byte() != 0 {}
                }
                if flags & 2 != 0 {
                    let crc = Self.crc(reader.bytes, in: reader.start ..< reader.offset) & 65535
                    guard try word(2) == crc else { throw Failure.invalid }
                }
            case .zlib:
                let header = Int(try reader.byte())
                let flags = Int(try reader.byte())
                guard header & 15 == 8, header >> 4 <= 7, (header * 256 + flags) % 31 == 0, flags & 32 == 0 else { throw Failure.invalid }
                window = 1 << ((header >> 4) + 8)
            case .raw:
                break
            case .automatic:
                throw Failure.invalid
            }
            output = ContiguousArray(repeating: 0, count: min(expected, input.count * 1032) + Self.slack)
            var fixedLiterals: Huffman?
            var fixedDistances: Huffman?
            var blocks = 0
            var final = false
            while !final {
                blocks += 1
                guard blocks <= 65536 else { throw Failure.invalid }
                let header = try reader.bits(3)
                final = header & 1 == 1
                switch header >> 1 {
                case 0:
                    reader.align()
                    let length = Int(try word(2))
                    guard try word(2) == UInt32(length ^ 65535), length <= limit - count, length <= reader.end - reader.offset else { throw Failure.invalid }
                    let end = count + length
                    if end > output.count - Self.slack { try Self.grow(&output, toHold: end, limit: limit) }
                    output.replaceSubrange(count ..< end, with: reader.bytes[reader.offset ..< reader.offset + length])
                    count = end
                    reader.offset += length
                case 1:
                    if fixedLiterals == nil { (fixedLiterals, fixedDistances) = (Self.fixedLiterals, Self.fixedDistances) }
                    try compressed(literals: &fixedLiterals!, distances: &fixedDistances!)
                case 2:
                    var (literals, distances) = try dynamicTrees()
                    try compressed(literals: &literals, distances: &distances)
                default:
                    throw Failure.invalid
                }
            }
            reader.align()
            switch format {
            case .gzip:
                guard try word(4) == Self.crc(output, in: 0 ..< count), try word(4) == UInt32(count) else { throw Failure.invalid }
            case .zlib:
                guard try word(4, littleEndian: false) == adler() else { throw Failure.invalid }
            case .raw, .automatic:
                break
            }
            guard allowsTrailingBytes || reader.offset == reader.end else { throw Failure.invalid }
            output.removeSubrange(count...)
            return Array(output)
        }
    }

    @inline(__always)
    private static func eightBytes<Bytes: RandomAccessCollection>(_ bytes: Bytes, at index: Int) -> UInt64 where Bytes.Element == UInt8, Bytes.Index == Int {
        guard index >= bytes.startIndex, index <= bytes.endIndex &- 8 else { return 0 }
        var word: UInt64 = 0
        for k in 0 ..< 8 { word |= UInt64(bytes[index &+ k]) &<< UInt64(k &* 8) }
        return word
    }
}
