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
        public let range: Range<Int>
        public let size: Int
        public let encoding: Encoding
        public let extracted: DeltaChecksum
        public let archived: DeltaChecksum?
    }

    public let path: [UInt8]
    public let kind: Kind
    public let mode: Int?
    public let target: [UInt8]?
    public let contents: Contents?
    public let removes: Bool
    public let extracts: Bool
    public let patches: Bool
    public let permissions: Int?

    public var onlyRemoves: Bool { removes && !extracts && !patches && permissions == nil }
}

public struct DeltaArchive {
    public typealias Hash = (DeltaChecksum.Style, [UInt8], Range<Int>) -> [UInt8]

    private static let headerSize = 28

    public let entries: [DeltaEntry]
    public let before: [UInt8]
    public let after: [UInt8]

    private let bytes: [UInt8]
    private let hash: Hash

    public init(_ bytes: [UInt8], limits: DeltaLimits = DeltaLimits(), hash: @escaping Hash) throws {
        let table = try Self.readTable(bytes, limits: limits)
        if let failure = table.failure { throw failure }
        (self.bytes, self.hash) = (bytes, hash)
        (entries, before, after) = (table.entries, table.before, table.after)
    }

    public func contents(of entry: DeltaEntry) throws -> [UInt8] {
        guard let contents = entry.contents else { return [] }
        if let archived = contents.archived, hash(archived.style, bytes, contents.range) != archived.bytes {
            throw DeltaFailure("", entry.path, " doesn't match its archived checksum")
        }
        guard let output = expand(contents), output.count == contents.size else { throw DeltaFailure("can't decompress ", entry.path, "") }
        guard hash(contents.extracted.style, output, 0 ..< output.count) == contents.extracted.bytes else {
            throw DeltaFailure("", entry.path, " doesn't match its checksum")
        }
        return output
    }

    private static func inflateZlib(_ bytes: [UInt8], in range: Range<Int>, size: Int) -> [UInt8]? {
        BoundedInflate.decompress(bytes, in: range, format: .zlib, maximumOutputSize: size, allowsTrailingBytes: true)
    }

    private func expand(_ contents: DeltaEntry.Contents) -> [UInt8]? {
        switch contents.encoding {
        case .stored:
            return Array(bytes[contents.range])
        case .zlib:
            return Self.inflateZlib(bytes, in: contents.range, size: contents.size)
        case .bzip2:
            var output = [UInt8](repeating: 0, count: contents.size)
            return telegram_update_delta_bzip2(UInt64(contents.range.lowerBound), bytes, contents.range.upperBound, &output, output.count) == TELEGRAM_RUST_DONE ? output : nil
        }
    }

    private static func bigEndian(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func readTable(_ bytes: [UInt8], limits: DeltaLimits) throws -> ArchiveTable {
        guard bytes.count >= Self.headerSize, bytes.starts(with: "xar!".utf8) else { throw DeltaFailure("the delta is not a xar archive") }
        let headerSize = Int(bigEndian(bytes[4 ..< 6])), version = bigEndian(bytes[6 ..< 8])
        let packed = bigEndian(bytes[8 ..< 16]), size = bigEndian(bytes[16 ..< 24])
        guard headerSize >= Self.headerSize, headerSize <= bytes.count, version == 1, packed <= UInt64(bytes.count - headerSize), size > 0, size <= UInt64(limits.tableBytes) else {
            throw DeltaFailure("the delta has a malformed header")
        }
        let start = headerSize + Int(packed)
        guard let table = inflateZlib(bytes, in: headerSize ..< start, size: Int(size)), table.count == Int(size) else { throw ArchiveTable.malformed }
        return try ArchiveTable(table, heap: start ..< bytes.count, limits: limits)
    }
}
