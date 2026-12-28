import Foundation
import TelegramRust

enum LoomUpdateArchive {
    enum Kind {
        case update
        case sources

        var code: UInt64 { self == .update ? 0 : 1 }
    }

    static let manifestName = "manifest.json"
    static let sourcesPrefix = "sources/"
    static let skinsPrefix = "skins/"

    static func isAllowedName(_ name: String) -> Bool { LoomUpdateFormat.checkName(3, name) }
    static func skinName(_ id: String) -> String { skinsPrefix + id + ".tgskin" }
    static func skinSignatureName(_ id: String) -> String { skinsPrefix + id + ".tgskin.sig" }
    static func isAllowedSourceName(_ name: String) -> Bool { LoomUpdateFormat.checkName(4, name) }

    static func files(_ data: Data, only: Set<String>? = nil, kind: Kind = .update) throws -> [String: Data] {
        var input = [UInt8]()
        let extra = only?.reduce(0) { $0 + 4 + $1.utf8.count } ?? 0
        input.reserveCapacity(5 + extra + data.count)
        input.append(only == nil ? 0 : 1)
        UpdateReader.appendU32(only?.count ?? 0, to: &input)
        if let only {
            for name in only {
                let bytes = Array(name.utf8)
                UpdateReader.appendU32(bytes.count, to: &input)
                input.append(contentsOf: bytes)
            }
        }
        input.append(contentsOf: data)
        var reader = try UpdateReader(telegram_screen_updates_archive_files(kind.code, input, input.count).bytes)
        let count = reader.u32()
        var out = [String: Data](minimumCapacity: count)
        for _ in 0 ..< count {
            let name = reader.string()
            out[name] = reader.slice(reader.u32())
        }
        return out
    }

    static func names(_ data: Data, kind: Kind = .update) throws -> [String] {
        let input = Array(data)
        var reader = try UpdateReader(telegram_screen_updates_archive_names(kind.code, input, input.count).bytes)
        return (0 ..< reader.u32()).map { _ in reader.string() }
    }
}
