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

    public static func decompress(_ bytes: [UInt8], in range: Range<Int>, format: Format = .automatic, maximumOutputSize limit: Int, allowsTrailingBytes: Bool = false) -> [UInt8]? {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= bytes.count, limit >= 0 else { return nil }
        var decoder = Decoder(bytes: bytes, range: range, limit: limit)
        return try? decoder.decode(format: format, allowsTrailingBytes: allowsTrailingBytes)
    }

    private enum Failure: Error {
        case invalid
    }

    private struct Huffman {
        private static let noTable: [UInt16] = [0]
        let counts: [Int]
        let symbols: [Int]
        let maximumLength: Int
        private let tableBits: Int
        private var readsBeforeTable = 64
        private(set) var table = Self.noTable

        init(_ lengths: [Int], complete: Bool = false) throws {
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
            self.maximumLength = maximumLength
            tableBits = min(maximumLength, 9, Int.bitWidth - symbols.count.leadingZeroBitCount + 1)
        }

        static func fixed(_ lengths: [Int]) -> Huffman {
            var tree = try! Huffman(lengths)
            tree.makeTable()
            return tree
        }

        mutating func countRead() {
            readsBeforeTable -= 1
            if readsBeforeTable == 0 { makeTable() }
        }

        private mutating func makeTable() {
            var table = [UInt16](repeating: 0, count: 1 << tableBits)
            var reversed = 0
            var index = 0
            for length in 1 ..< tableBits + 1 {
                for _ in 0 ..< counts[length] {
                    let entry = UInt16(symbols[index] << 4 | length)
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
        private var available = 0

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
        private mutating func fill() {
            guard available < 32 else { return }
            if end - offset >= 4 {
                let word = UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
                buffered |= UInt64(word) &<< UInt64(available)
                available += 32
                offset += 4
            } else {
                while offset < end {
                    buffered |= UInt64(bytes[offset]) &<< UInt64(available)
                    available += 8
                    offset += 1
                }
            }
        }

        @inline(__always)
        private mutating func drop(_ count: Int) {
            buffered = buffered &>> UInt64(count)
            available -= count
        }

        @inline(__always)
        mutating func bits(_ count: Int) throws -> Int {
            fill()
            guard count <= available else { throw Failure.invalid }
            let value = Int(truncatingIfNeeded: buffered & ((1 &<< UInt64(count)) - 1))
            drop(count)
            return value
        }

        @inline(__always)
        mutating func symbol(_ tree: inout Huffman) throws -> Int {
            fill()
            let entry = Int(tree.table[Int(truncatingIfNeeded: buffered) & (tree.table.count - 1)])
            guard entry != 0 else { return try longSymbol(&tree) }
            guard entry & 15 <= available else { throw Failure.invalid }
            drop(entry & 15)
            return entry >> 4
        }

        @inline(never)
        private mutating func longSymbol(_ tree: inout Huffman) throws -> Int {
            tree.countRead()
            var bits = buffered
            var code = 0
            var first = 0
            var index = 0
            for length in 1 ..< tree.maximumLength + 1 {
                code |= Int(truncatingIfNeeded: bits & 1)
                bits = bits &>> 1
                let count = tree.counts[length]
                if code < first + count {
                    guard length <= available else { throw Failure.invalid }
                    drop(length)
                    return tree.symbols[index + code - first]
                }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Failure.invalid
        }

        mutating func align() {
            offset -= available / 8
            buffered = 0
            available = 0
        }
    }

    private struct Decoder {
        private static let fixedLiterals = Huffman.fixed(Array(repeating: 8, count: 144) + Array(repeating: 9, count: 112) + Array(repeating: 7, count: 24) + Array(repeating: 8, count: 8))
        private static let fixedDistances = Huffman.fixed(Array(repeating: 5, count: 32))
        private static let lengthBases = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        private static let lengthExtras = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        private static let distanceBases = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
        private static let distanceExtras = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
        private static let codeOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        private static let crcTables: [UInt32] = {
            var tables = (UInt32(0) ..< 256).map { index in
                (0 ..< 8).reduce(index) { (value: UInt32, _) -> UInt32 in
                    let next = value >> 1
                    return value & 1 == 0 ? next : next ^ 0xedb88320
                }
            }
            for index in 256 ..< 2048 {
                let value = tables[index - 256]
                tables.append(tables[Int(value & 255)] ^ (value >> 8))
            }
            return tables
        }()

        private let limit: Int
        private var reader: Reader
        private var window = 32768
        private var output: [UInt8]
        private var count = 0

        init(bytes: [UInt8], range: Range<Int>, limit: Int) {
            self.limit = limit
            reader = Reader(bytes: bytes, range: range)
            output = [UInt8](repeating: 0, count: min(limit, range.count * 4))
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
        private static func grow(_ output: inout [UInt8], toHold count: Int, limit: Int) {
            let size = min(limit, max(count, output.count * 2, 1024))
            output.append(contentsOf: [UInt8](repeating: 0, count: size - output.count))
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
            var codes = try Huffman(codeLengths, complete: true)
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
            return try (Huffman(Array(lengths[..<literals])), Huffman(Array(lengths[literals...])))
        }

        @inline(__always)
        private static func copy(_ output: inout [UInt8], from source: Int, to target: Int, count: Int) {
            guard source >= 0, source < target, count >= 0, count <= output.count - target else { return }
            for index in 0 ..< count {
                output[target &+ index] = output[source &+ index]
            }
        }

        private mutating func compressed(literals: inout Huffman, distances: inout Huffman) throws {
            var value = try reader.symbol(&literals)
            guard value != 256 else { return }
            var literals = literals, distances = distances
            let lengthBases = Self.lengthBases, lengthExtras = Self.lengthExtras
            let distanceBases = Self.distanceBases, distanceExtras = Self.distanceExtras
            var input = reader
            var output = self.output
            self.output = []
            var written = count
            while value != 256 {
                if value < 256 {
                    if written == output.count {
                        guard written < limit else { throw Failure.invalid }
                        Self.grow(&output, toHold: written + 1, limit: limit)
                    }
                    output[written] = UInt8(truncatingIfNeeded: value)
                    written += 1
                } else {
                    let index = value - 257
                    guard index < lengthBases.count else { throw Failure.invalid }
                    let length = try lengthBases[index] + input.bits(lengthExtras[index])
                    let distanceSymbol = try input.symbol(&distances)
                    guard distanceSymbol < distanceBases.count else { throw Failure.invalid }
                    let distance = try distanceBases[distanceSymbol] + input.bits(distanceExtras[distanceSymbol])
                    guard distance <= written, distance <= window, length <= limit - written else { throw Failure.invalid }
                    let end = written + length
                    if end > output.count { Self.grow(&output, toHold: end, limit: limit) }
                    Self.copy(&output, from: written - distance, to: written, count: length)
                    written = end
                }
                value = try input.symbol(&literals)
            }
            reader = input
            self.output = output
            count = written
        }

        private static func crc(_ bytes: [UInt8], in range: Range<Int>) -> UInt32 {
            let tables = crcTables
            var value: UInt32 = 0xffffffff
            var index = range.lowerBound
            while range.upperBound - index >= 8 {
                let low = value ^ word(bytes, index), high = word(bytes, index + 4)
                let first = tables[1792 + Int(low & 255)] ^ tables[1536 + Int(low >> 8 & 255)] ^ tables[1280 + Int(low >> 16 & 255)] ^ tables[1024 + Int(low >> 24)]
                let second = tables[768 + Int(high & 255)] ^ tables[512 + Int(high >> 8 & 255)] ^ tables[256 + Int(high >> 16 & 255)] ^ tables[Int(high >> 24)]
                value = first ^ second
                index += 8
            }
            while index < range.upperBound {
                value = tables[Int((value ^ UInt32(bytes[index])) & 255)] ^ (value >> 8)
                index += 1
            }
            return value ^ 0xffffffff
        }

        @inline(__always)
        private static func word(_ bytes: [UInt8], _ index: Int) -> UInt32 {
            UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16 | UInt32(bytes[index + 3]) << 24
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
            let format = format == .automatic ? (reader.bytes[reader.start ..< reader.end].starts(with: [0x1f, 0x8b]) ? Format.gzip : .zlib) : format
            switch format {
            case .gzip:
                guard try reader.byte() == 0x1f, try reader.byte() == 0x8b, try reader.byte() == 8 else { throw Failure.invalid }
                let flags = try reader.byte()
                guard flags & 0xe0 == 0 else { throw Failure.invalid }
                for _ in 0 ..< 6 { _ = try reader.byte() }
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
                    if end > output.count { Self.grow(&output, toHold: end, limit: limit) }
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
            return output
        }
    }
}
