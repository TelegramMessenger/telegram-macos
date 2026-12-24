struct USDZArchive {
    private static let maxEntries = 4096
    private static let endRecordBytes = 22
    private static let maxCommentBytes = 65_535

    private let bytes: [UInt8]
    private(set) var entries: [String: Range<Int>] = [:]
    private(set) var rootName = ""

    static func isArchive(_ bytes: [UInt8]) -> Bool {
        bytes.starts(with: [0x50, 0x4b, 0x03, 0x04])
    }

    init(_ bytes: [UInt8]) throws {
        self.bytes = bytes
        var cursor = try USDZArchive.directory(bytes)
        _ = try cursor.advance(10)
        let count = Int(try cursor.u16())
        _ = try cursor.u32()
        let start = Int(try cursor.u32())
        guard count <= USDZArchive.maxEntries, start <= bytes.count else { throw ModelReaderError.malformed }
        cursor = ByteCursor(bytes, offset: start)
        for _ in 0 ..< count {
            guard try cursor.u32() == 0x0201_4b50 else { throw ModelReaderError.malformed }
            _ = try cursor.advance(6)
            let method = try cursor.u16()
            _ = try cursor.advance(8)
            let compressed = Int(try cursor.u32())
            let size = Int(try cursor.u32())
            let nameLength = Int(try cursor.u16())
            let extraLength = Int(try cursor.u16())
            let commentLength = Int(try cursor.u16())
            _ = try cursor.advance(8)
            let header = Int(try cursor.u32())
            let name = String(decoding: bytes[try cursor.advance(nameLength)], as: UTF8.self)
            _ = try cursor.advance(extraLength + commentLength)
            guard method == 0, compressed == size else { throw ModelReaderError.unsupportedFormat }
            guard header <= bytes.count else { throw ModelReaderError.malformed }
            var local = ByteCursor(bytes, offset: header)
            guard try local.u32() == 0x0403_4b50 else { throw ModelReaderError.malformed }
            _ = try local.advance(22)
            let localName = Int(try local.u16())
            let localExtra = Int(try local.u16())
            _ = try local.advance(localName + localExtra)
            let data = try local.advance(size)
            if name.hasSuffix("/") {
                continue
            }
            if rootName.isEmpty {
                rootName = name
            }
            entries[name] = data
        }
        guard !rootName.isEmpty else { throw ModelReaderError.emptyModel }
    }

    private static func directory(_ bytes: [UInt8]) throws -> ByteCursor {
        guard bytes.count >= endRecordBytes else { throw ModelReaderError.malformed }
        let last = bytes.count - endRecordBytes
        for offset in stride(from: last, through: max(0, last - maxCommentBytes), by: -1)
        where bytes[offset] == 0x50 && bytes[offset + 1] == 0x4b && bytes[offset + 2] == 5 && bytes[offset + 3] == 6 {
            return ByteCursor(bytes, offset: offset)
        }
        throw ModelReaderError.malformed
    }

    func file(_ name: String) -> [UInt8]? {
        entries[name].map { Array(bytes[$0]) }
    }

    static func resolve(_ asset: String, from layer: String) -> String? {
        var parts = layer.split(separator: "/").dropLast().map(String.init)
        guard !asset.hasPrefix("/"), !asset.contains("://") else { return nil }
        for part in asset.split(separator: "/") {
            if part == "." {
                continue
            }
            if part == ".." {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            } else {
                parts.append(String(part))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }
}
