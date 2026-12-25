import Foundation

struct H264Units {
    private static let highProfiles: Set<UInt8> = [100, 110, 122, 144]

    private enum Kind {
        static let sequence: UInt8 = 7
        static let picture: UInt8 = 8
        static let delimiter: UInt8 = 9
    }

    private let units: [Data]

    init(_ stream: Data) {
        var units: [Data] = [], start: Data.Index?, zeros = 0
        func close(at end: Data.Index) {
            if let start, start < end { units.append(stream[start ..< end]) }
        }
        for (index, byte) in zip(stream.indices, stream) {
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
        close(at: stream.endIndex - zeros)
        self.units = units
    }

    var decoderConfiguration: Data? {
        guard let sequence = first(Kind.sequence), sequence.count > 4, let picture = first(Kind.picture), max(sequence.count, picture.count) <= Int(UInt16.max) else { return nil }
        let profile = Data(sequence.dropFirst().prefix(3))
        var result = Data([1]) + profile + [0xFF, 0xE1] + Self.sized(sequence, bytes: 2) + [1] + Self.sized(picture, bytes: 2)
        if Self.highProfiles.contains(profile[0]) { result += [0xFD, 0xF8, 0xF8, 0] }
        return result
    }

    var sample: Data {
        units.reduce(into: Data()) { result, unit in
            if ![Kind.sequence, Kind.picture, Kind.delimiter].contains(Self.kind(unit)) { result += Self.sized(unit, bytes: 4) }
        }
    }

    private func first(_ kind: UInt8) -> Data? { units.first { Self.kind($0) == kind } }

    private static func kind(_ unit: Data) -> UInt8 { (unit.first ?? 0) & 0x1F }

    private static func sized(_ unit: Data, bytes: Int) -> Data {
        Data((0 ..< bytes).reversed().map { UInt8(truncatingIfNeeded: unit.count >> ($0 * 8)) }) + unit
    }
}
