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

    public static func gunzip(_ data: Data, maximumOutputSize: Int) -> Data? {
        return decompress(data, format: .gzip, maximumOutputSize: maximumOutputSize)
    }

    public static func decompress(_ data: Data, format: Format = .automatic, maximumOutputSize limit: Int) -> Data? {
        guard !data.isEmpty, data.count <= maximumInputSize, limit >= 0, limit <= maximumOutputSize else {
            return nil
        }
        return try? Decoder(bytes: Array(data), limit: limit).decode(format: format)
    }

    private enum Failure: Error {
        case invalid
    }

    private struct Huffman {
        let counts: [Int]
        let symbols: [Int]
        let maximumLength: Int

        init(_ lengths: [Int], complete: Bool = false) throws {
            var counts = [Int](repeating: 0, count: 16)
            for length in lengths {
                guard (0 ... 15).contains(length) else { throw Failure.invalid }
                counts[length] += 1
            }
            let maximumLength = lengths.max() ?? 0
            var remaining = 1
            for length in 1 ... 15 {
                remaining = remaining * 2 - counts[length]
                guard remaining >= 0 else { throw Failure.invalid }
            }
            guard remaining == 0 || (!complete && maximumLength <= 1) else { throw Failure.invalid }
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1 ..< 15 {
                offsets[length + 1] = offsets[length] + counts[length]
            }
            var symbols = [Int](repeating: 0, count: lengths.count - counts[0])
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
            self.counts = counts
            self.symbols = symbols
            self.maximumLength = maximumLength
        }
    }

    private final class Decoder {
        private static let fixedLiterals = try! Huffman(Array(repeating: 8, count: 144) + Array(repeating: 9, count: 112) + Array(repeating: 7, count: 24) + Array(repeating: 8, count: 8))
        private static let fixedDistances = try! Huffman(Array(repeating: 5, count: 32))
        private static let lengthBases = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        private static let lengthExtras = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        private static let distanceBases = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
        private static let distanceExtras = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
        private static let codeOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        private static let crcTable: [UInt32] = (0 ..< 256).map { index in
            var value = UInt32(index)
            for _ in 0 ..< 8 {
                value = value & 1 == 0 ? value >> 1 : (value >> 1) ^ 0xedb88320
            }
            return value
        }

        private let bytes: [UInt8]
        private let limit: Int
        private var offset = 0
        private var buffered: UInt32 = 0
        private var available = 0
        private var window = 32768
        private var output: [UInt8] = []

        init(bytes: [UInt8], limit: Int) {
            self.bytes = bytes
            self.limit = limit
            output.reserveCapacity(min(limit, 65536))
        }

        private func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw Failure.invalid }
            let value = bytes[offset]
            offset += 1
            return value
        }

        private func bits(_ count: Int) throws -> Int {
            while available < count {
                buffered |= UInt32(try byte()) << available
                available += 8
            }
            let value = Int(buffered & ((1 << count) - 1))
            buffered >>= count
            available -= count
            return value
        }

        private func word(_ count: Int, littleEndian: Bool = true) throws -> UInt32 {
            var result: UInt32 = 0
            for index in 0 ..< count {
                let shift = littleEndian ? index * 8 : (count - index - 1) * 8
                result |= UInt32(try byte()) << shift
            }
            return result
        }

        private func align() {
            buffered = 0
            available = 0
        }

        private func symbol(_ tree: Huffman) throws -> Int {
            guard tree.maximumLength > 0 else { throw Failure.invalid }
            var code = 0
            var first = 0
            var index = 0
            for length in 1 ... tree.maximumLength {
                code |= try bits(1)
                let count = tree.counts[length]
                if code >= first, code < first + count {
                    let symbolIndex = index + code - first
                    guard tree.symbols.indices.contains(symbolIndex) else { throw Failure.invalid }
                    return tree.symbols[symbolIndex]
                }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Failure.invalid
        }

        private func dynamicTrees() throws -> (Huffman, Huffman) {
            let literals = try bits(5) + 257
            let distances = try bits(5) + 1
            let codeCount = try bits(4) + 4
            guard literals <= 286 else { throw Failure.invalid }
            var codeLengths = [Int](repeating: 0, count: 19)
            for index in 0 ..< codeCount {
                codeLengths[Self.codeOrder[index]] = try bits(3)
            }
            let codes = try Huffman(codeLengths, complete: true)
            var lengths: [Int] = []
            lengths.reserveCapacity(literals + distances)
            while lengths.count < literals + distances {
                let value = try symbol(codes)
                if value < 16 {
                    lengths.append(value)
                } else {
                    let repeated: Int
                    let count: Int
                    switch value {
                    case 16:
                        guard let last = lengths.last else { throw Failure.invalid }
                        repeated = last
                        count = try bits(2) + 3
                    case 17:
                        repeated = 0
                        count = try bits(3) + 3
                    case 18:
                        repeated = 0
                        count = try bits(7) + 11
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

        private func compressed(literals: Huffman, distances: Huffman) throws {
            while true {
                let value = try symbol(literals)
                if value < 256 {
                    guard output.count < limit else { throw Failure.invalid }
                    output.append(UInt8(value))
                } else if value == 256 {
                    return
                } else {
                    let index = value - 257
                    guard index < Self.lengthBases.count else { throw Failure.invalid }
                    let count = try Self.lengthBases[index] + bits(Self.lengthExtras[index])
                    let distanceSymbol = try symbol(distances)
                    guard distanceSymbol < Self.distanceBases.count else { throw Failure.invalid }
                    let distance = try Self.distanceBases[distanceSymbol] + bits(Self.distanceExtras[distanceSymbol])
                    guard distance <= output.count, distance <= window, count <= limit - output.count else { throw Failure.invalid }
                    for _ in 0 ..< count {
                        output.append(output[output.count - distance])
                    }
                }
            }
        }

        private static func crc<S: Sequence>(_ bytes: S) -> UInt32 where S.Element == UInt8 {
            var value: UInt32 = 0xffffffff
            for byte in bytes {
                value = crcTable[Int((value ^ UInt32(byte)) & 255)] ^ (value >> 8)
            }
            return value ^ 0xffffffff
        }

        private func adler() -> UInt32 {
            var a: UInt32 = 1
            var b: UInt32 = 0
            for byte in output {
                a = (a + UInt32(byte)) % 65521
                b = (b + a) % 65521
            }
            return (b << 16) | a
        }

        func decode(format: Format) throws -> Data {
            let format = format == .automatic ? (bytes.starts(with: [0x1f, 0x8b]) ? Format.gzip : .zlib) : format
            switch format {
            case .gzip:
                guard try byte() == 0x1f, try byte() == 0x8b, try byte() == 8 else { throw Failure.invalid }
                let flags = try byte()
                guard flags & 0xe0 == 0 else { throw Failure.invalid }
                for _ in 0 ..< 6 { _ = try byte() }
                if flags & 4 != 0 {
                    let size = Int(try word(2))
                    guard size <= bytes.count - offset else { throw Failure.invalid }
                    offset += size
                }
                for flag: UInt8 in [8, 16] where flags & flag != 0 {
                    while try byte() != 0 {}
                }
                if flags & 2 != 0 {
                    let crc = Self.crc(bytes[..<offset]) & 65535
                    guard try word(2) == crc else { throw Failure.invalid }
                }
            case .zlib:
                let header = Int(try byte())
                let flags = Int(try byte())
                guard header & 15 == 8, header >> 4 <= 7, (header * 256 + flags) % 31 == 0, flags & 32 == 0 else { throw Failure.invalid }
                window = 1 << ((header >> 4) + 8)
            case .raw:
                break
            case .automatic:
                throw Failure.invalid
            }
            var blocks = 0
            var final = false
            while !final {
                blocks += 1
                guard blocks <= 65536 else { throw Failure.invalid }
                final = try bits(1) == 1
                switch try bits(2) {
                case 0:
                    align()
                    let count = Int(try word(2))
                    guard try word(2) == UInt32(count ^ 65535), count <= limit - output.count, count <= bytes.count - offset else { throw Failure.invalid }
                    output.append(contentsOf: bytes[offset ..< offset + count])
                    offset += count
                case 1:
                    try compressed(literals: Self.fixedLiterals, distances: Self.fixedDistances)
                case 2:
                    let (literals, distances) = try dynamicTrees()
                    try compressed(literals: literals, distances: distances)
                default:
                    throw Failure.invalid
                }
            }
            align()
            switch format {
            case .gzip:
                guard try word(4) == Self.crc(output), try word(4) == UInt32(output.count) else { throw Failure.invalid }
            case .zlib:
                guard try word(4, littleEndian: false) == adler() else { throw Failure.invalid }
            case .raw, .automatic:
                break
            }
            guard offset == bytes.count else { throw Failure.invalid }
            return Data(output)
        }
    }
}
