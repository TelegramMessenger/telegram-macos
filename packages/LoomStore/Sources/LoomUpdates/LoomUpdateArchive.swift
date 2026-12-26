import BoundedInflate
import Foundation

enum LoomUpdateArchive {
    enum Kind {
        case update
        case sources

        var maxEntries: Int { self == .update ? LoomUpdateFormat.maxFiles + 1 : LoomUpdateFormat.maxSourceFiles + 1 }
        var maxName: Int { self == .update ? 128 : sourcesPrefix.utf8.count + LoomUpdateFormat.maxSourcePath }
        func allows(_ name: String) -> Bool { self == .update ? isAllowedName(name) : isAllowedSourceName(name) }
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

    static func skinName(_ id: String) -> String { skinsPrefix + id + ".tgskin" }
    static func skinSignatureName(_ id: String) -> String { skinsPrefix + id + ".tgskin.sig" }

    static func isAllowedSourceName(_ name: String) -> Bool {
        if name == manifestName { return true }
        guard name.hasPrefix(sourcesPrefix) else { return false }
        return LoomUpdateFormat.isSafeSourcePath(String(name.dropFirst(sourcesPrefix.count)))
    }

    static func files(_ data: Data, only: Set<String>? = nil, kind: Kind = .update) throws -> [String: Data] {
        try mapErrors {
            var out: [String: Data] = [:], unpacked = 0
            for entry in try directory(data, kind: kind) where only?.contains(entry.name) ?? true {
                let content = try BoundedZip.read(entry, from: data)
                guard content.count <= LoomUpdateFormat.maxUnpacked - unpacked else { throw BoundedZip.Failure.sizeLimit }
                unpacked += content.count
                out[entry.name] = content
            }
            return out
        }
    }

    static func names(_ data: Data, kind: Kind = .update) throws -> [String] {
        try mapErrors { try directory(data, kind: kind).map(\.name) }
    }

    private static func directory(_ data: Data, kind: Kind) throws -> [BoundedZip.Entry] {
        try BoundedZip.directory(
            data, maxArchiveBytes: LoomUpdateFormat.maxArchive, maxEntries: kind.maxEntries, maxNameBytes: kind.maxName,
            maxMemberBytes: max(LoomUpdateFormat.maxFile, LoomUpdateFormat.maxManifest), allowsEntry: kind.allows
        )
    }

    private static func mapErrors<T>(_ work: () throws -> T) throws -> T {
        do {
            return try work()
        } catch BoundedZip.Failure.sizeLimit {
            throw LoomUpdateError("the archive exceeds its size limit")
        } catch BoundedZip.Failure.unsupported {
            throw LoomUpdateError("the archive uses an unsupported zip feature")
        } catch let BoundedZip.Failure.unexpectedEntry(name) {
            throw LoomUpdateError("the archive holds an unexpected or repeated member \(name)")
        } catch {
            throw LoomUpdateError("the archive is malformed")
        }
    }
}
