import Foundation
import PlatformServices

public struct WindowsH264Stream {
    private enum Unit {
        static let sequence: UInt8 = 7
        static let picture: UInt8 = 8
        static let delimiter: UInt8 = 9
    }

    private static let highProfiles: Set<UInt8> = [100, 110, 122, 144]

    private let sequence: [UInt8]
    private let picture: [UInt8]

    public init?(header: [UInt8]) {
        let units = Self.units(header)
        guard let sequence = units.first(where: { Self.kind($0) == Unit.sequence }), sequence.count > 4, sequence.count <= Int(UInt16.max) - 64,
              let picture = units.first(where: { Self.kind($0) == Unit.picture }), picture.count <= Int(UInt16.max) else { return nil }
        self.sequence = Array(sequence)
        self.picture = Array(picture)
    }

    public func decoderConfiguration(look: PlatformVideoFrame.Look) -> Data {
        let sequence = WindowsH264Sequence(sequence).map { $0.unit(look: look) }.flatMap { $0.count <= Int(UInt16.max) ? $0 : nil } ?? sequence
        func sized(_ unit: [UInt8]) -> [UInt8] { [UInt8(unit.count >> 8), UInt8(unit.count & 0xFF)] + unit }
        let samples: [UInt8] = Self.highProfiles.contains(sequence[1]) ? [0xFD, 0xF8, 0xF8, 0] : []
        var result: [UInt8] = [1, sequence[1], sequence[2], sequence[3], 0xFF, 0xE1]
        result += sized(sequence)
        result.append(1)
        result += sized(picture)
        return Data(result + samples)
    }

    public static func lengthPrefixed(_ stream: [UInt8]) -> Data {
        var result = Data(capacity: stream.count + 16)
        for unit in units(stream) where ![Unit.sequence, Unit.picture, Unit.delimiter].contains(kind(unit)) {
            let count = UInt32(unit.count)
            result.append(contentsOf: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: count >> $0) })
            result.append(contentsOf: unit)
        }
        return result
    }

    private static func kind(_ unit: ArraySlice<UInt8>) -> UInt8 { (unit.first ?? 0) & 0x1F }

    private static func units(_ stream: [UInt8]) -> [ArraySlice<UInt8>] {
        var result: [ArraySlice<UInt8>] = []
        var start: Int?
        var zeros = 0
        func close(at end: Int) {
            guard let start, start < end else { return }
            result.append(stream[start ..< end])
        }
        for (index, byte) in stream.enumerated() {
            if byte == 0 {
                zeros += 1
                continue
            }
            if byte == 1, zeros >= 2 {
                close(at: index - zeros)
                start = index + 1
            }
            zeros = 0
        }
        close(at: stream.count - zeros)
        return result
    }
}

struct WindowsH264Sequence {
    private let bits: [Bool]
    private let signal: Range<Int>

    init?(_ unit: [UInt8]) {
        var bits: [Bool] = [], zeros = 0
        for byte in unit {
            if zeros >= 2, byte == 3 {
                zeros = 0
                continue
            }
            zeros = byte == 0 ? zeros + 1 : 0
            bits += (0 ..< 8).map { byte & (0x80 >> $0) != 0 }
        }
        guard let end = bits.lastIndex(of: true) else { return nil }
        var reader = Reader(bits: Array(bits[...end]))
        guard let signal = reader.signal() else { return nil }
        self.bits = reader.bits
        self.signal = signal
    }

    func unit(look: PlatformVideoFrame.Look) -> [UInt8] {
        let unspecified = 5, code = look.matrix == .bt601 ? 6 : 1
        func field(_ value: Int, _ count: Int) -> [Bool] { (0 ..< count).reversed().map { value >> $0 & 1 == 1 } }
        var bits = bits[..<signal.lowerBound] + [true] + field(unspecified, 3) + [look.isFullRange, true]
        bits += field(code, 8) + field(code, 8) + field(code, 8) + self.bits[signal.upperBound...]
        bits += [Bool](repeating: false, count: (8 - bits.count % 8) % 8)
        var result: [UInt8] = [], zeros = 0
        for start in stride(from: 0, to: bits.count, by: 8) {
            let byte = bits[start ..< start + 8].reduce(0) { $0 << 1 | ($1 ? 1 : 0) } as UInt8
            if zeros >= 2, byte <= 3 {
                result.append(3)
                zeros = 0
            }
            zeros = byte == 0 ? zeros + 1 : 0
            result.append(byte)
        }
        return result
    }

    private struct Reader {
        let bits: [Bool]
        private var position = 0

        init(bits: [Bool]) { self.bits = bits }

        mutating func signal() -> Range<Int>? {
            guard skip(8) != nil, number(8) == 100, skip(16) != nil, code() != nil,
                  code() == 1, code() == 0, code() == 0, flag() != nil, flag() == false,
                  code() != nil, let order = code(), order != 1, order != 0 || code() != nil,
                  code() != nil, flag() != nil, code() != nil, code() != nil,
                  let isProgressive = flag(), isProgressive || flag() != nil, flag() != nil,
                  let isCropped = flag(), !isCropped || (0 ..< 4).allSatisfy({ _ in code() != nil }),
                  flag() == true, let hasAspect = flag() else { return nil }
            if hasAspect {
                guard let aspect = number(8), aspect != 255 || skip(32) != nil else { return nil }
            }
            guard let hasOverscan = flag(), !hasOverscan || flag() != nil else { return nil }
            let start = position
            guard let hasSignal = flag() else { return nil }
            if hasSignal {
                guard skip(4) != nil, let hasColors = flag(), !hasColors || skip(24) != nil else { return nil }
            }
            return start ..< position
        }

        private mutating func skip(_ count: Int) -> Void? {
            guard count <= bits.count - position else { return nil }
            position += count
            return ()
        }

        private mutating func flag() -> Bool? { number(1).map { $0 == 1 } }

        private mutating func number(_ count: Int) -> Int? {
            let start = position
            return skip(count).map { bits[start ..< start + count].reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
        }

        private mutating func code() -> Int? {
            var zeros = 0
            while let bit = flag(), !bit { zeros += 1 }
            guard zeros <= 32, let rest = number(zeros) else { return nil }
            return (1 << zeros) - 1 + rest
        }
    }
}
