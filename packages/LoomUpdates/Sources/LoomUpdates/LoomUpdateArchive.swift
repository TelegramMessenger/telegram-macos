import BoundedInflate
import Foundation

enum LoomUpdateArchive {
    enum Kind {
        case update
        case sources

        var maxEntries: Int {
            switch self {
            case .update: return LoomUpdateFormat.maxFiles + 1
            case .sources: return LoomUpdateFormat.maxSourceFiles + 1
            }
        }

        var maxName: Int {
            switch self {
            case .update: return 128
            case .sources: return sourcesPrefix.utf8.count + LoomUpdateFormat.maxSourcePath
            }
        }

        func allows(_ name: String) -> Bool {
            switch self {
            case .update: return isAllowedName(name)
            case .sources: return isAllowedSourceName(name)
            }
        }
    }

    private struct Entry {
        let name: String
        let method: Int
        let compressed: Int
        let size: Int
        let offset: Int
    }

    static let manifestName = "manifest.json"
    static let sourcesPrefix = "sources/"

    static func isAllowedName(_ name: String) -> Bool {
        if name == manifestName { return true }
        guard name.hasSuffix(".loomb") else { return false }
        return LoomUpdateFormat.isValidScreenId(String(name.dropLast(".loomb".count)))
    }

    static func isAllowedSourceName(_ name: String) -> Bool {
        if name == manifestName { return true }
        guard name.hasPrefix(sourcesPrefix) else { return false }
        return LoomUpdateFormat.isSafeSourcePath(String(name.dropFirst(sourcesPrefix.count)))
    }

    static func files(_ data: Data, only: Set<String>? = nil, kind: Kind = .update) throws -> [String: Data] {
        guard data.count <= LoomUpdateFormat.maxArchive else { throw LoomUpdateError("the archive is over \(LoomUpdateFormat.maxArchive) bytes") }
        let bytes = [UInt8](data)
        let entries = try directory(bytes, kind: kind)
        var out: [String: Data] = [:]
        var unpacked = 0
        for entry in entries where only?.contains(entry.name) ?? true {
            let local = entry.offset
            guard local >= 0, local + 30 <= bytes.count, word(bytes, local) == 0x0403_4b50 else { throw LoomUpdateError("bad local header for \(entry.name)") }
            let flags = short(bytes, local + 6)
            let method = short(bytes, local + 8)
            let nameLength = short(bytes, local + 26)
            let extraLength = short(bytes, local + 28)
            let start = local + 30 + nameLength + extraLength
            guard flags & 0x0009 == 0, method == entry.method, start + entry.compressed <= bytes.count,
                  String(bytes: bytes[(local + 30) ..< (local + 30 + nameLength)], encoding: .utf8) == entry.name else {
                throw LoomUpdateError("the local header of \(entry.name) does not match the directory")
            }
            let stored = Data(bytes[start ..< (start + entry.compressed)])
            let content: Data
            if entry.method == 0 {
                guard entry.compressed == entry.size else { throw LoomUpdateError("\(entry.name) has a stored size mismatch") }
                content = stored
            } else {
                guard entry.size > 0, let inflated = BoundedInflate.decompress(stored, format: .raw, maximumOutputSize: entry.size), inflated.count == entry.size else {
                    throw LoomUpdateError("\(entry.name) does not inflate to \(entry.size) bytes")
                }
                content = inflated
            }
            unpacked += content.count
            guard unpacked <= LoomUpdateFormat.maxUnpacked else { throw LoomUpdateError("the archive unpacks to more than \(LoomUpdateFormat.maxUnpacked) bytes") }
            out[entry.name] = content
        }
        return out
    }

    static func names(_ data: Data, kind: Kind = .update) throws -> [String] {
        try directory([UInt8](data), kind: kind).map(\.name)
    }

    private static func directory(_ bytes: [UInt8], kind: Kind) throws -> [Entry] {
        let end = bytes.count - 22
        guard end >= 0 else { throw LoomUpdateError("not a zip archive") }
        var eocd = -1
        var candidate = end
        while candidate >= max(0, end - 0xFFFF) {
            if word(bytes, candidate) == 0x0605_4b50, candidate + 22 + short(bytes, candidate + 20) == bytes.count {
                eocd = candidate
                break
            }
            candidate -= 1
        }
        guard eocd >= 0 else { throw LoomUpdateError("the archive has no end of central directory") }
        let disk = short(bytes, eocd + 4)
        let directoryDisk = short(bytes, eocd + 6)
        let onDisk = short(bytes, eocd + 8)
        let count = short(bytes, eocd + 10)
        let size = Int(word(bytes, eocd + 12))
        let offset = Int(word(bytes, eocd + 16))
        guard disk == 0, directoryDisk == 0, onDisk == count, count >= 1, count <= kind.maxEntries,
              offset >= 0, size >= 0, offset + size <= eocd else {
            throw LoomUpdateError("the archive directory is malformed")
        }
        var entries: [Entry] = []
        var names = Set<String>()
        var cursor = offset
        for _ in 0 ..< count {
            guard cursor + 46 <= offset + size, word(bytes, cursor) == 0x0201_4b50 else { throw LoomUpdateError("bad directory entry") }
            let flags = short(bytes, cursor + 8)
            let method = short(bytes, cursor + 10)
            let compressed = word(bytes, cursor + 20)
            let uncompressed = word(bytes, cursor + 24)
            let nameLength = short(bytes, cursor + 28)
            let extraLength = short(bytes, cursor + 30)
            let commentLength = short(bytes, cursor + 32)
            let startDisk = short(bytes, cursor + 34)
            let local = word(bytes, cursor + 42)
            let next = cursor + 46 + nameLength + extraLength + commentLength
            guard next <= offset + size, nameLength > 0, nameLength <= kind.maxName,
                  let name = String(bytes: bytes[(cursor + 46) ..< (cursor + 46 + nameLength)], encoding: .utf8) else {
                throw LoomUpdateError("bad directory entry name")
            }
            guard flags & 0x0009 == 0, method == 0 || method == 8, startDisk == 0,
                  compressed != 0xFFFF_FFFF, uncompressed != 0xFFFF_FFFF, local != 0xFFFF_FFFF,
                  Int(uncompressed) <= max(LoomUpdateFormat.maxFile, LoomUpdateFormat.maxManifest), Int(compressed) <= LoomUpdateFormat.maxArchive else {
                throw LoomUpdateError("\(name) uses an unsupported zip feature or is too large")
            }
            guard kind.allows(name), names.insert(name).inserted else { throw LoomUpdateError("the archive holds an unexpected or repeated member \(name)") }
            entries.append(Entry(name: name, method: method, compressed: Int(compressed), size: Int(uncompressed), offset: Int(local)))
            cursor = next
        }
        return entries
    }

    private static func short(_ bytes: [UInt8], _ at: Int) -> Int {
        guard at >= 0, at + 2 <= bytes.count else { return -1 }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8
    }

    private static func word(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        guard at >= 0, at + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
}
