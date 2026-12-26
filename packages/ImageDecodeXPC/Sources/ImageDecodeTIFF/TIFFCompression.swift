import BoundedInflate
import PictureCompression

enum TIFFCompression: Int {
    case none = 1
    case ccittRLE = 2
    case group3 = 3
    case group4 = 4
    case lzw = 5
    case jpeg = 7
    case deflate = 8
    case ccittRLEW = 32771
    case oldDeflate = 32946
    case packBits = 32773

    static let spareBytes = 65536

    var allowsPredictor: Bool { [.lzw, .deflate, .oldDeflate].contains(self) }
    var isDeflate: Bool { self == .deflate || self == .oldDeflate }
    var isFax: Bool { [.ccittRLE, .group3, .group4, .ccittRLEW].contains(self) }

    func expanded(_ source: [UInt8], in range: Range<Int>, size: Int, isCancelled: () -> Bool) -> [UInt8] {
        switch self {
        case .none, .ccittRLE, .group3, .group4, .ccittRLEW, .jpeg: return []
        case .lzw:
            let isOld = range.count > 1 && source[range.lowerBound] == 0 && source[range.lowerBound + 1] & 1 == 1
            return LZWReader.expand(source, in: range, size: size, isReversed: isOld, growsEarly: !isOld, isCancelled: isCancelled)
        case .deflate, .oldDeflate:
            guard range.count > 2 else { return [] }
            return BoundedInflate.decompress(source, in: range.dropFirst(2), format: .raw, maximumOutputSize: size + Self.spareBytes, allowsTrailingBytes: true, keepsPartialOutput: true) ?? []
        case .packBits: return Self.packBits(source, in: range, size: size, isCancelled: isCancelled)
        }
    }

    private static func packBits(_ source: [UInt8], in range: Range<Int>, size: Int, isCancelled: () -> Bool) -> [UInt8] {
        var output: [UInt8] = [], position = range.lowerBound
        output.reserveCapacity(size)
        var steps = 0
        while position < range.upperBound, output.count < size {
            steps += 1
            if steps & 0xffff == 0, isCancelled() { break }
            let header = Int(source[position]), room = size - output.count
            position += 1
            if header < 128 {
                guard header < range.upperBound - position else { break }
                output.append(contentsOf: source[position ..< position + min(header + 1, room)])
                position += header + 1
            } else if header > 128 {
                guard position < range.upperBound else { break }
                output.append(contentsOf: repeatElement(source[position], count: min(257 - header, room)))
                position += 1
            }
        }
        return output
    }
}
