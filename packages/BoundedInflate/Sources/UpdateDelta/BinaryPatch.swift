public struct BinaryPatch {
    public struct Damaged: Error {
        public init() {}
    }

    private static let headerSize = 32
    private static let chunkSize = 1 << 20

    public let newSize: Int
    private var control: Section
    private var difference: Section
    private var extra: Section

    public init(_ patch: [UInt8], maximumSize: Int) throws {
        guard patch.count >= Self.headerSize else { throw Damaged() }
        let isCompressed = patch.starts(with: "BSDIFF40".utf8)
        guard isCompressed || patch.starts(with: "BSDIFN40".utf8) else { throw Damaged() }
        let room = patch.count - Self.headerSize
        let controlSize = Self.offset(patch, 8), differenceSize = Self.offset(patch, 16)
        newSize = Self.offset(patch, 24)
        guard (0 ... room).contains(controlSize), (0 ... room - controlSize).contains(differenceSize), (0 ... maximumSize).contains(newSize) else { throw Damaged() }
        let first = Self.headerSize + controlSize, second = first + differenceSize
        control = Section(bytes: patch, range: Self.headerSize ..< first, isCompressed: isCompressed)
        difference = Section(bytes: patch, range: first ..< second, isCompressed: isCompressed)
        extra = Section(bytes: patch, range: second ..< patch.count, isCompressed: isCompressed)
    }

    public mutating func apply(to old: [UInt8], write: ([UInt8], Int) throws -> Void) throws {
        var chunk = [UInt8](repeating: 0, count: min(newSize, Self.chunkSize))
        var filled = 0, written = 0, place = 0
        var record = [UInt8](repeating: 0, count: 24)
        func stream(_ total: Int, from section: inout Section, addingOld: Bool = false) throws {
            var left = total
            while left > 0 {
                let count = min(left, chunk.count - filled)
                try section.read(into: &chunk, at: filled, count: count)
                if addingOld {
                    Self.add(old, from: place, to: &chunk, at: filled, count: count)
                    place += count
                }
                filled += count
                left -= count
                if filled == chunk.count {
                    try write(chunk, filled)
                    filled = 0
                }
            }
        }
        while written < newSize {
            try control.read(into: &record, at: 0, count: 24)
            let add = Self.offset(record, 0), copy = Self.offset(record, 8), seek = Self.offset(record, 16)
            guard add >= 0, copy >= 0, add <= newSize - written, copy <= newSize - written - add else { throw Damaged() }
            let (reached, addOverflows) = place.addingReportingOverflow(add)
            let (next, seekOverflows) = reached.addingReportingOverflow(seek)
            guard !addOverflows, !seekOverflows else { throw Damaged() }
            try stream(add, from: &difference, addingOld: true)
            try stream(copy, from: &extra)
            written += add + copy
            place = next
        }
        if filled > 0 { try write(chunk, filled) }
    }

    private static func add(_ old: [UInt8], from place: Int, to chunk: inout [UInt8], at start: Int, count: Int) {
        guard place > -count, place < old.count else { return }
        let first = max(0, -place), last = min(count, old.count - place)
        for index in first ..< last { chunk[start + index] &+= old[place + index] }
    }

    static func offset(_ bytes: [UInt8], _ start: Int) -> Int {
        var value = Int(bytes[start + 7] & 0x7F)
        for index in (start ..< start + 7).reversed() { value = value << 8 | Int(bytes[index]) }
        return bytes[start + 7] & 0x80 == 0 ? value : -value
    }

    private struct Section {
        let bytes: [UInt8]
        var range: Range<Int>
        let isCompressed: Bool
        var decoder: Bzip2Decoder?

        init(bytes: [UInt8], range: Range<Int>, isCompressed: Bool) {
            (self.bytes, self.range, self.isCompressed) = (bytes, range, isCompressed)
        }

        mutating func read(into output: inout [UInt8], at start: Int, count: Int) throws {
            guard count > 0 else { return }
            if isCompressed {
                if decoder == nil { decoder = try Bzip2Decoder(bytes, in: range) }
                try decoder?.read(into: &output, at: start, count: count)
            } else {
                guard count <= range.count else { throw Damaged() }
                output.replaceSubrange(start ..< start + count, with: bytes[range.lowerBound ..< range.lowerBound + count])
                range = range.lowerBound + count ..< range.upperBound
            }
        }
    }
}
