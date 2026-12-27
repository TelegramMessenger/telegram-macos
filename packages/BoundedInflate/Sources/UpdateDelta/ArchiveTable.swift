import TelegramRust

struct ArchiveTable {
    static let malformed = DeltaFailure("the delta's table of contents is malformed")

    let failure: DeltaFailure?
    let before: [UInt8]
    let after: [UInt8]
    let entries: [DeltaEntry]

    init(_ bytes: [UInt8], heap: Range<Int> = 0 ..< 0, limits: DeltaLimits = DeltaLimits()) throws {
        let limits = [limits.entries, limits.tableBytes, limits.fileBytes, limits.pathBytes, limits.nameBytes]
        let input = limits.flatMap { limit in (0 ..< 8).map { UInt8(truncatingIfNeeded: limit >> ($0 * 8)) } } + bytes
        guard let answer = telegram_update_delta_table(UInt64(heap.count), input, input.count).bytes else { throw Self.malformed }
        var reader = AnswerReader(bytes: answer)
        guard reader.number(1) == 1 else {
            let failure = DeltaFailure(reader.rest)
            guard failure != Self.malformed else { throw failure }
            (self.failure, before, after, entries) = (failure, [], [], [])
            return
        }
        failure = nil
        before = reader.bytes(40)
        after = reader.bytes(40)
        entries = (0 ..< reader.number(4)).map { _ in reader.entry(heap: heap.lowerBound) }
    }
}

private struct AnswerReader {
    let bytes: [UInt8]
    var position = 0

    var rest: [UInt8] { Array(bytes[position...]) }

    mutating func number(_ size: Int) -> Int {
        defer { position += size }
        return (0 ..< size).reduce(0) { $0 | Int(bytes[position + $1]) << ($1 * 8) }
    }

    mutating func bytes(_ count: Int) -> [UInt8] {
        defer { position += count }
        return Array(bytes[position ..< position + count])
    }

    mutating func optional<Value>(_ read: (inout Self) -> Value) -> Value? { number(1) == 1 ? read(&self) : nil }

    mutating func checksum() -> DeltaChecksum {
        let style = [DeltaChecksum.Style.sha1, .sha256, .sha512][number(1)]
        return DeltaChecksum(style: style, bytes: bytes(style.size))
    }

    mutating func contents(heap: Int) -> DeltaEntry.Contents {
        let start = heap + number(8), end = heap + number(8)
        return DeltaEntry.Contents(range: start ..< end, size: number(8), encoding: [.stored, .bzip2, .zlib][number(1)], extracted: checksum(), archived: optional { $0.checksum() })
    }

    mutating func entry(heap: Int) -> DeltaEntry {
        let path = bytes(number(4)), kind = [DeltaEntry.Kind.file, .folder, .link][number(1)], flags = number(1)
        return DeltaEntry(path: path, kind: kind, mode: optional { $0.number(2) }, target: optional { $0.bytes($0.number(4)) }, contents: optional { $0.contents(heap: heap) },
                          removes: flags & 1 != 0, extracts: flags & 2 != 0, patches: flags & 4 != 0, permissions: optional { $0.number(2) })
    }
}
