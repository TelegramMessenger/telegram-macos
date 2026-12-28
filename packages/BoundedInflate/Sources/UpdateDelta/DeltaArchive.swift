import BoundedInflate
import TelegramRust

public struct DeltaChecksum: Equatable {
    public enum Style: Int32 {
        case sha1 = 1
        case sha256
        case sha512

        public var size: Int {
            switch self {
            case .sha1: return 20
            case .sha256: return 32
            case .sha512: return 64
            }
        }
    }

    public let style: Style
    public let bytes: [UInt8]

    public static func hexadecimal(_ bytes: [UInt8]) -> [UInt8] {
        let digits = Array("0123456789abcdef".utf8)
        return bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }
    }
}

public struct DeltaEntry {
    public enum Kind {
        case file
        case folder
        case link
    }

    public enum Encoding {
        case stored
        case bzip2
        case zlib
    }

    public struct Contents {
        public fileprivate(set) var range = 0 ..< 0
        public fileprivate(set) var size = 0
        public fileprivate(set) var encoding = Encoding.stored
        public fileprivate(set) var extracted: DeltaChecksum?
        public fileprivate(set) var archived: DeltaChecksum?
    }

    public fileprivate(set) var path: [UInt8] = []
    public fileprivate(set) var kind = Kind.file
    public fileprivate(set) var mode: Int?
    public fileprivate(set) var target: [UInt8]?
    public fileprivate(set) var contents: Contents?
    public fileprivate(set) var removes = false
    public fileprivate(set) var extracts = false
    public fileprivate(set) var patches = false
    public fileprivate(set) var permissions: Int?

    public var onlyRemoves: Bool { removes && !extracts && !patches && permissions == nil }
}

public struct DeltaArchive {
    public typealias Hash = (DeltaChecksum.Style, [UInt8], Range<Int>) -> [UInt8]

    private static let headerSize = 28
    private static let malformedTable = DeltaFailure("the delta's table of contents is malformed")

    public private(set) var entries: [DeltaEntry] = []
    public private(set) var before: [UInt8] = []
    public private(set) var after: [UInt8] = []

    private let bytes: [UInt8]
    private let hash: Hash

    public init(_ bytes: [UInt8], limits: DeltaLimits = DeltaLimits(), hash: @escaping Hash) throws {
        (self.bytes, self.hash) = (bytes, hash)
        guard bytes.count >= Self.headerSize, bytes.starts(with: "xar!".utf8) else { throw DeltaFailure("the delta is not a xar archive") }
        let headerSize = Int(Self.bigEndian(bytes[4 ..< 6])), version = Self.bigEndian(bytes[6 ..< 8])
        let packed = Self.bigEndian(bytes[8 ..< 16]), size = Self.bigEndian(bytes[16 ..< 24])
        guard headerSize >= Self.headerSize, headerSize <= bytes.count, version == 1, packed <= UInt64(bytes.count - headerSize), size > 0, size <= UInt64(limits.tableBytes) else {
            throw DeltaFailure("the delta has a malformed header")
        }
        let start = headerSize + Int(packed)
        guard let table = inflateZlib(headerSize ..< start, size: Int(size)), table.count == Int(size) else { throw Self.malformedTable }
        var input: [UInt8] = []
        input.reserveCapacity(56 + table.count)
        for v in [limits.entries, limits.tableBytes, limits.fileBytes, limits.pathBytes, limits.nameBytes, start, bytes.count - start] {
            Self.appendUInt64(UInt64(max(0, v)), to: &input)
        }
        input.append(contentsOf: table)
        guard let out = telegram_update_delta_open(0, input, input.count).bytes, let status = out.first else {
            throw Self.malformedTable
        }
        guard status == 0 else { throw DeltaFailure(message: Array(out.dropFirst())) }
        var cursor = 1
        guard cursor + 80 <= out.count else { throw Self.malformedTable }
        before = Array(out[cursor ..< cursor + 40]); cursor += 40
        after = Array(out[cursor ..< cursor + 40]); cursor += 40
        guard let count = Self.readUInt32(out, &cursor) else { throw Self.malformedTable }
        entries.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let path = Self.readBytes(out, &cursor), cursor + 2 <= out.count else { throw Self.malformedTable }
            var entry = DeltaEntry()
            entry.path = path
            let kindByte = out[cursor]; cursor += 1
            entry.kind = kindByte == 0 ? .file : kindByte == 1 ? .folder : .link
            let hasMode = out[cursor]; cursor += 1
            if hasMode != 0 {
                guard let mode = Self.readUInt16(out, &cursor) else { throw Self.malformedTable }
                entry.mode = mode
            }
            guard cursor < out.count else { throw Self.malformedTable }
            let hasTarget = out[cursor]; cursor += 1
            if hasTarget != 0 {
                guard let target = Self.readBytes(out, &cursor) else { throw Self.malformedTable }
                entry.target = target
            }
            guard cursor < out.count else { throw Self.malformedTable }
            let flags = out[cursor]; cursor += 1
            entry.removes = (flags & 1) != 0
            entry.extracts = (flags & 2) != 0
            entry.patches = (flags & 4) != 0
            if (flags & 8) != 0 {
                guard let perm = Self.readUInt16(out, &cursor) else { throw Self.malformedTable }
                entry.permissions = perm
            }
            if (flags & 16) != 0 {
                guard let rangeStart = Self.readUInt64(out, &cursor),
                      let rangeEnd = Self.readUInt64(out, &cursor),
                      let contentSize = Self.readUInt64(out, &cursor),
                      cursor < out.count else { throw Self.malformedTable }
                let encByte = out[cursor]; cursor += 1
                let encoding: DeltaEntry.Encoding = encByte == 0 ? .stored : encByte == 1 ? .bzip2 : .zlib
                let archived = try Self.readOptionalChecksum(out, &cursor)
                guard let extracted = try Self.readOptionalChecksum(out, &cursor) else { throw Self.malformedTable }
                entry.contents = DeltaEntry.Contents(
                    range: Int(rangeStart) ..< Int(rangeEnd),
                    size: Int(contentSize),
                    encoding: encoding,
                    extracted: extracted,
                    archived: archived
                )
            }
            entries.append(entry)
        }
    }

    public func contents(of entry: DeltaEntry) throws -> [UInt8] {
        guard let contents = entry.contents else { return [] }
        if let archived = contents.archived, hash(archived.style, bytes, contents.range) != archived.bytes {
            throw DeltaFailure("", entry.path, " doesn't match its archived checksum")
        }
        guard let output = expand(contents), output.count == contents.size else { throw DeltaFailure("can't decompress ", entry.path, "") }
        guard let extracted = contents.extracted, hash(extracted.style, output, 0 ..< output.count) == extracted.bytes else {
            throw DeltaFailure("", entry.path, " doesn't match its checksum")
        }
        return output
    }

    private func inflateZlib(_ range: Range<Int>, size: Int) -> [UInt8]? {
        BoundedInflate.decompress(bytes, in: range, format: .zlib, maximumOutputSize: size, allowsTrailingBytes: true)
    }

    private func expand(_ contents: DeltaEntry.Contents) -> [UInt8]? {
        switch contents.encoding {
        case .stored:
            return Array(bytes[contents.range])
        case .zlib:
            return inflateZlib(contents.range, size: contents.size)
        case .bzip2:
            let packed = Array(bytes[contents.range])
            return telegram_update_delta_expand_bzip2(UInt64(contents.size), packed, packed.count).bytes
        }
    }

    private static func bigEndian(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func appendUInt64(_ value: UInt64, to out: inout [UInt8]) {
        var v = value.littleEndian
        for _ in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: v)); v >>= 8 }
    }

    private static func readUInt16(_ bytes: [UInt8], _ cursor: inout Int) -> Int? {
        guard cursor + 2 <= bytes.count else { return nil }
        let value = UInt16(bytes[cursor]) | (UInt16(bytes[cursor + 1]) << 8)
        cursor += 2
        return Int(value)
    }

    private static func readUInt32(_ bytes: [UInt8], _ cursor: inout Int) -> Int? {
        guard cursor + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[cursor]) | (UInt32(bytes[cursor + 1]) << 8) | (UInt32(bytes[cursor + 2]) << 16) | (UInt32(bytes[cursor + 3]) << 24)
        cursor += 4
        return Int(value)
    }

    private static func readUInt64(_ bytes: [UInt8], _ cursor: inout Int) -> UInt64? {
        guard cursor + 8 <= bytes.count else { return nil }
        var value: UInt64 = 0
        for i in (0 ..< 8).reversed() { value = (value << 8) | UInt64(bytes[cursor + i]) }
        cursor += 8
        return value
    }

    private static func readBytes(_ bytes: [UInt8], _ cursor: inout Int) -> [UInt8]? {
        guard let length = readUInt32(bytes, &cursor), cursor + length <= bytes.count else { return nil }
        let slice = Array(bytes[cursor ..< cursor + length])
        cursor += length
        return slice
    }

    private static func readOptionalChecksum(_ bytes: [UInt8], _ cursor: inout Int) throws -> DeltaChecksum? {
        guard cursor < bytes.count else { throw Self.malformedTable }
        let styleByte = bytes[cursor]; cursor += 1
        if styleByte == 0 { return nil }
        guard let style = DeltaChecksum.Style(rawValue: Int32(styleByte)), cursor < bytes.count else { throw Self.malformedTable }
        let length = Int(bytes[cursor]); cursor += 1
        guard cursor + length <= bytes.count else { throw Self.malformedTable }
        let digest = Array(bytes[cursor ..< cursor + length])
        cursor += length
        return DeltaChecksum(style: style, bytes: digest)
    }
}
