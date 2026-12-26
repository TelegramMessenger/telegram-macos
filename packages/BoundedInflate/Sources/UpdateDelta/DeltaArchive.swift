import BoundedInflate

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
    private static let attributesName = "binary-delta-attributes"
    private static let treeHashLength = 40

    public private(set) var entries: [DeltaEntry] = []
    public private(set) var before: [UInt8] = []
    public private(set) var after: [UInt8] = []

    private let bytes: [UInt8]
    private let limits: DeltaLimits
    private let hash: Hash
    private var heap = 0 ..< 0

    public init(_ bytes: [UInt8], limits: DeltaLimits = DeltaLimits(), hash: @escaping Hash) throws {
        (self.bytes, self.limits, self.hash) = (bytes, limits, hash)
        let table = try readTable()
        guard table.tag(of: table.root) == .xar else { throw Self.malformedTable }
        try readAttributes(table)
        let lists = table.children(of: table.root).filter { table.tag(of: $0) == .toc }
        guard lists.count == 1 else { throw Self.malformedTable }
        for file in table.children(of: lists[0]) where table.tag(of: file) == .file {
            try readFile(table, file, under: [], depth: 0, underLink: false)
        }
        try checkUniquePaths()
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
            var output = [UInt8](repeating: 0, count: contents.size)
            do {
                var decoder = try Bzip2Decoder(bytes, in: contents.range)
                try decoder.read(into: &output, at: 0, count: output.count)
                try decoder.finish()
                return output
            } catch {
                return nil
            }
        }
    }

    private static let malformedTable = DeltaFailure("the delta's table of contents is malformed")
    private static let kinds: [String: DeltaEntry.Kind] = ["file": .file, "directory": .folder, "symlink": .link]
    private static let encodings: [String: DeltaEntry.Encoding] = ["application/x-bzip2": .bzip2, "application/x-gzip": .zlib, "application/octet-stream": .stored]
    private static let checksumStyles: [String: DeltaChecksum.Style] = ["sha1": .sha1, "sha256": .sha256, "sha512": .sha512]

    private static func utf8(_ bytes: [UInt8]?) -> String? { bytes.map { String(decoding: $0, as: UTF8.self) } }

    private static func bigEndian(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private mutating func readTable() throws -> ArchiveTable {
        guard bytes.count >= Self.headerSize, bytes.starts(with: "xar!".utf8) else { throw DeltaFailure("the delta is not a xar archive") }
        let headerSize = Int(Self.bigEndian(bytes[4 ..< 6])), version = Self.bigEndian(bytes[6 ..< 8])
        let packed = Self.bigEndian(bytes[8 ..< 16]), size = Self.bigEndian(bytes[16 ..< 24])
        guard headerSize >= Self.headerSize, headerSize <= bytes.count, version == 1, packed <= UInt64(bytes.count - headerSize), size > 0, size <= UInt64(limits.tableBytes) else {
            throw DeltaFailure("the delta has a malformed header")
        }
        let start = headerSize + Int(packed)
        heap = start ..< bytes.count
        guard let table = inflateZlib(headerSize ..< start, size: Int(size)), table.count == Int(size) else { throw Self.malformedTable }
        do {
            return try ArchiveTable(table)
        } catch {
            throw Self.malformedTable
        }
    }

    private mutating func readAttributes(_ table: ArchiveTable) throws {
        var isSupported = false
        for element in table.children(of: table.root) where table.tag(of: element) == .subdoc {
            guard table.attribute("subdoc_name", of: element)?.elementsEqual(Self.attributesName.utf8) == true else { continue }
            for child in table.children(of: element) {
                let text = table.trimmedText(of: child)
                switch table.tag(of: child) {
                case .majorVersion?:
                    guard Self.number(text) == 2 else { throw DeltaFailure("unsupported delta version") }
                    isSupported = true
                case .beforeTree? where text.count == Self.treeHashLength:
                    before = text
                case .afterTree? where text.count == Self.treeHashLength:
                    after = text
                default:
                    break
                }
            }
        }
        guard isSupported else { throw DeltaFailure("unsupported delta version") }
        guard !before.isEmpty, !after.isEmpty else { throw DeltaFailure("the delta has no tree hashes") }
    }

    private mutating func readFile(_ table: ArchiveTable, _ element: Int, under parent: [UInt8], depth: Int, underLink: Bool) throws {
        guard depth <= limits.pathBytes / 2 else { throw DeltaFailure("the delta is nested too deeply") }
        var entry = DeltaEntry(), name: [UInt8]?, type: [UInt8]?
        for child in table.children(of: element) {
            switch table.tag(of: child) {
            case .name?:
                guard name == nil, let text = Self.name(table, child) else { throw DeltaFailure("the delta has an unsupported entry name") }
                name = text
            case .type?:
                type = table.trimmedText(of: child)
            case .mode?:
                guard let mode = Self.number(table.trimmedText(of: child), radix: 8), mode <= 0o7777 else { throw DeltaFailure("the delta has an unsupported mode") }
                entry.mode = Int(mode)
            case .link?:
                entry.target = table.text(of: child)
            case .data?:
                entry.contents = try readContents(table, child)
            case .delete?:
                entry.removes = true
            case .extract?:
                entry.extracts = true
            case .binaryDelta?:
                entry.patches = true
            case .modPermissions?:
                let permissions = Self.number(table.trimmedText(of: child))
                guard permissions == 0o755 || permissions == 0o644 else { throw DeltaFailure("the delta has unsupported permissions") }
                entry.permissions = permissions.map(Int.init)
            case .ea?, .acl?, .flags?, .ext2?, .FinderInfo?:
                throw DeltaFailure("the delta has an unsupported entry")
            default:
                break
            }
        }
        guard let name, DeltaPaths.isSafeComponent(name[...], limit: limits.nameBytes) else { throw DeltaFailure("the delta has an unsafe entry path") }
        guard let kind = Self.utf8(type).flatMap({ Self.kinds[$0] }) else { throw DeltaFailure("the delta has an unsupported entry") }
        entry.kind = kind
        entry.path = parent.isEmpty ? name : parent + [0x2F] + name
        guard DeltaPaths.isSafeEntryPath(entry.path, limits: limits) else { throw DeltaFailure("the delta has an unsafe entry path") }
        guard !underLink || entry.onlyRemoves else { throw DeltaFailure("the delta has an entry under a link") }
        try check(entry)
        guard entries.count < limits.entries else { throw DeltaFailure("the delta has too many entries") }
        entries.append(entry)
        for child in table.children(of: element) where table.tag(of: child) == .file {
            try readFile(table, child, under: entry.path, depth: depth + 1, underLink: underLink || entry.kind == .link)
        }
    }

    private func check(_ entry: DeltaEntry) throws {
        if entry.extracts {
            if entry.kind == .link {
                guard let target = entry.target, !target.isEmpty, target.count < limits.pathBytes else { throw DeltaFailure("the delta has a link without a target") }
            } else if let mode = entry.mode, mode != 0o755, mode != 0o644 || entry.kind == .folder {
                throw DeltaFailure("the delta has an unsupported mode")
            }
        }
        guard !entry.patches || entry.contents != nil else { throw DeltaFailure("the delta has a patch without data") }
    }

    private func readContents(_ table: ArchiveTable, _ element: Int) throws -> DeltaEntry.Contents {
        var contents = DeltaEntry.Contents(), length: UInt64?, offset: UInt64?, size: UInt64?
        for child in table.children(of: element) {
            switch table.tag(of: child) {
            case .length?:
                length = Self.number(table.trimmedText(of: child))
            case .offset?:
                offset = Self.number(table.trimmedText(of: child))
            case .size?:
                size = Self.number(table.trimmedText(of: child))
            case .encoding?:
                guard let encoding = Self.utf8(table.attribute("style", of: child)).flatMap({ Self.encodings[$0] }) else { throw DeltaFailure("the delta has an unsupported encoding") }
                contents.encoding = encoding
            case .extractedChecksum?:
                contents.extracted = try Self.checksum(table, child)
            case .archivedChecksum?:
                contents.archived = try Self.checksum(table, child)
            default:
                break
            }
        }
        guard let length, let offset, let size, contents.extracted != nil else { throw DeltaFailure("the delta has incomplete data") }
        guard offset <= UInt64(heap.count), length <= UInt64(heap.count) - offset else { throw DeltaFailure("the delta's data is out of bounds") }
        guard size <= UInt64(limits.fileBytes) else { throw DeltaFailure("the delta has an entry that is too large") }
        contents.range = heap.lowerBound + Int(offset) ..< heap.lowerBound + Int(offset + length)
        contents.size = Int(size)
        return contents
    }

    private func checkUniquePaths() throws {
        var paths = Set<[UInt8]>(minimumCapacity: entries.count)
        for entry in entries where !paths.insert(entry.path).inserted { throw DeltaFailure("the delta lists ", entry.path, " twice") }
    }

    private static func name(_ table: ArchiveTable, _ element: Int) -> [UInt8]? {
        let text = table.text(of: element)
        guard let encoding = table.attribute("enctype", of: element) else { return text }
        return encoding.elementsEqual("base64".utf8) ? base64(text) : nil
    }

    private static func checksum(_ table: ArchiveTable, _ element: Int) throws -> DeltaChecksum {
        let style = utf8(table.attribute("style", of: element)).flatMap { checksumStyles[$0] }
        let digits = table.trimmedText(of: element).map { Character(Unicode.Scalar($0)).hexDigitValue }
        guard let style, digits.count == style.size * 2, !digits.contains(nil) else { throw DeltaFailure("the delta has an unsupported checksum") }
        return DeltaChecksum(style: style, bytes: stride(from: 0, to: digits.count, by: 2).map { UInt8((digits[$0] ?? 0) << 4 | (digits[$0 + 1] ?? 0)) })
    }

    static func number(_ text: [UInt8], radix: UInt64 = 10) -> UInt64? {
        guard !text.isEmpty else { return nil }
        var value: UInt64 = 0
        for byte in text {
            guard byte >= 0x30, UInt64(byte - 0x30) < radix else { return nil }
            let (product, overflows) = value.multipliedReportingOverflow(by: radix)
            let (sum, carries) = product.addingReportingOverflow(UInt64(byte - 0x30))
            guard !overflows, !carries else { return nil }
            value = sum
        }
        return value
    }

    static func base64(_ text: [UInt8]) -> [UInt8]? {
        var output: [UInt8] = [], buffer: UInt32 = 0, bits = 0, isPadded = false
        for byte in text {
            let value: UInt8
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D: continue
            case 0x3D:
                isPadded = true
                continue
            case 0x41 ... 0x5A: value = byte - 0x41
            case 0x61 ... 0x7A: value = byte - 0x61 + 26
            case 0x30 ... 0x39: value = byte - 0x30 + 52
            case 0x2B: value = 62
            case 0x2F: value = 63
            default: return nil
            }
            guard !isPadded else { return nil }
            buffer = buffer << 6 | UInt32(value)
            bits += 6
            if bits >= 8 {
                bits -= 8
                output.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
            }
        }
        return output.contains(0) ? nil : output
    }
}
