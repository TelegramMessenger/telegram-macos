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

    static let skinsPrefix = "skins/"

    static func isAllowedName(_ name: String) -> Bool {
        if name == manifestName { return true }
        if name.hasPrefix(skinsPrefix) {
            let file = String(name.dropFirst(skinsPrefix.count))
            for suffix in [".tgskin", ".tgskin.sig"] where file.hasSuffix(suffix) {
                return LoomUpdateFormat.isValidScreenId(String(file.dropLast(suffix.count)))
            }
            return false
        }
        guard name.hasSuffix(".loomb") else { return false }
        return LoomUpdateFormat.isValidScreenId(String(name.dropLast(".loomb".count)))
    }

    static func skinName(_ id: String) -> String {
        skinsPrefix + id + ".tgskin"
    }

    static func skinSignatureName(_ id: String) -> String {
        skinsPrefix + id + ".tgskin.sig"
    }

    static func isAllowedSourceName(_ name: String) -> Bool {
        if name == manifestName { return true }
        guard name.hasPrefix(sourcesPrefix) else { return false }
        return LoomUpdateFormat.isSafeSourcePath(String(name.dropFirst(sourcesPrefix.count)))
    }

    static func files(_ data: Data, only: Set<String>? = nil, kind: Kind = .update) throws -> [String: Data] {
        guard data.count <= LoomUpdateFormat.maxArchive else { throw LoomUpdateError("the archive is over \(LoomUpdateFormat.maxArchive) bytes") }
        let entries = try directory(data, kind: kind)
        var out: [String: Data] = [:]
        var unpacked = 0
        for entry in entries where only?.contains(entry.name) ?? true {
            let local = data.startIndex + entry.offset
            guard local + 30 <= data.endIndex, word(data, local) == 0x0403_4b50 else { throw LoomUpdateError("bad local header for \(entry.name)") }
            let flags = short(data, local + 6)
            let method = short(data, local + 8)
            let nameLength = short(data, local + 26)
            let extraLength = short(data, local + 28)
            let start = local + 30 + nameLength + extraLength
            guard flags & 0x0009 == 0, method == entry.method, start + entry.compressed <= data.endIndex,
                  String(bytes: data[(local + 30) ..< (local + 30 + nameLength)], encoding: .utf8) == entry.name else {
                throw LoomUpdateError("the local header of \(entry.name) does not match the directory")
            }
            let range = start ..< (start + entry.compressed)
            let content: Data
            if entry.method == 0 {
                guard entry.compressed == entry.size else { throw LoomUpdateError("\(entry.name) has a stored size mismatch") }
                content = data.subdata(in: range)
            } else {
                guard entry.size > 0, let inflated = BoundedInflate.decompress(data[range], format: .raw, maximumOutputSize: entry.size), inflated.count == entry.size else {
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
        try directory(data, kind: kind).map(\.name)
    }

    private static func directory(_ data: Data, kind: Kind) throws -> [Entry] {
        guard data.count >= 22 else { throw LoomUpdateError("not a zip archive") }
        let end = data.endIndex - 22
        let eocd: Int
        if word(data, end) == 0x0605_4b50, short(data, end + 20) == 0 {
            eocd = end
        } else {
            let start = max(data.startIndex, end - 0xffff)
            let tail = Array(data[start ..< data.endIndex])
            guard let index = (0 ..< tail.count - 22).reversed().first(where: { isEndRecord(tail, $0) }) else {
                throw LoomUpdateError("the archive has no end of central directory")
            }
            eocd = start + index
        }
        let disk = short(data, eocd + 4)
        let directoryDisk = short(data, eocd + 6)
        let onDisk = short(data, eocd + 8)
        let count = short(data, eocd + 10)
        let size = Int(word(data, eocd + 12))
        let offset = data.startIndex + Int(word(data, eocd + 16))
        guard disk == 0, directoryDisk == 0, onDisk == count, count >= 1, count <= kind.maxEntries,
              offset + size <= eocd else {
            throw LoomUpdateError("the archive directory is malformed")
        }
        let bytes = Array(data[offset ..< offset + size])
        var entries: [Entry] = []
        var names = Set<String>()
        var cursor = 0
        for _ in 0 ..< count {
            guard cursor + 46 <= size, word(bytes, cursor) == 0x0201_4b50 else { throw LoomUpdateError("bad directory entry") }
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
            guard next <= size, nameLength > 0, nameLength <= kind.maxName,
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

    private static func isEndRecord(_ tail: [UInt8], _ at: Int) -> Bool {
        guard tail[at] == 0x50, word(tail, at) == 0x0605_4b50 else { return false }
        let commentLength: Int = short(tail, at + 20)
        let recordEnd: Int = at + 22 + commentLength
        return recordEnd == tail.count
    }

    private static func short<Bytes: RandomAccessCollection>(_ bytes: Bytes, _ at: Int) -> Int where Bytes.Element == UInt8, Bytes.Index == Int {
        guard at >= bytes.startIndex, at + 2 <= bytes.endIndex else { return -1 }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8
    }

    private static func word<Bytes: RandomAccessCollection>(_ bytes: Bytes, _ at: Int) -> UInt32 where Bytes.Element == UInt8, Bytes.Index == Int {
        guard at >= bytes.startIndex, at + 4 <= bytes.endIndex else { return 0 }
        return UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
}
