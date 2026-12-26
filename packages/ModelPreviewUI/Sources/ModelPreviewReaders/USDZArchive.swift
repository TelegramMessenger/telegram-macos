import BoundedInflate

struct USDZArchive {
    private static let maxEntries = 4096

    private let bytes: [UInt8]
    private(set) var entries: [String: Range<Int>] = [:]
    private(set) var rootName = ""

    static func isArchive(_ bytes: [UInt8]) -> Bool {
        bytes.starts(with: [0x50, 0x4b, 0x03, 0x04])
    }

    init(_ bytes: [UInt8]) throws {
        self.bytes = bytes
        do {
            for entry in try BoundedZip.directory(bytes, maxArchiveBytes: bytes.count, maxEntries: Self.maxEntries, allowsDeflate: false, allowsEmpty: true) {
                let data = try BoundedZip.payloadRange(of: entry, in: bytes)
                if entry.name.hasSuffix("/") { continue }
                if rootName.isEmpty { rootName = entry.name }
                entries[entry.name] = data
            }
        } catch BoundedZip.Failure.unsupported {
            throw ModelReaderError.unsupportedFormat
        } catch {
            throw ModelReaderError.malformed
        }
        guard !rootName.isEmpty else { throw ModelReaderError.emptyModel }
    }

    func file(_ name: String) -> [UInt8]? {
        entries[name].map { Array(bytes[$0]) }
    }

    static func resolve(_ asset: String, from layer: String) -> String? {
        var parts = layer.split(separator: "/").dropLast().map(String.init)
        guard !asset.hasPrefix("/"), !asset.contains("://") else { return nil }
        for part in asset.split(separator: "/") {
            if part == "." { continue }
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
