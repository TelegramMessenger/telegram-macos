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

    static func skinName(_ id: String) -> String { skinsPrefix + id + ".tgskin" }
    static func skinSignatureName(_ id: String) -> String { skinsPrefix + id + ".tgskin.sig" }

    static func files(_ data: Data, only: Set<String>? = nil, kind: Kind = .update) throws -> [String: Data] {
        var input = [UInt8]()
        let extra = only?.reduce(0) { $0 + 4 + $1.utf8.count } ?? 0
        input.reserveCapacity(5 + extra + data.count)
        input.append(only == nil ? 0 : 1)
        input.append(littleEndian: UInt32(only?.count ?? 0))
        if let only {
            for name in only {
                input.append(counted: name.utf8)
            }
        }
        input.append(contentsOf: data)
        var reader = try TelegramRustReader(update: telegram_screen_updates_archive_files(kind.code, input, input.count).bytes)
        guard let count = reader.items(of: 8) else { throw invalidUpdateReply }
        var out = [String: Data](minimumCapacity: count)
        for _ in 0 ..< count {
            guard let name = reader.string(), let contents = reader.slice() else { throw invalidUpdateReply }
            out[name] = Data(contents)
        }
        return out
    }

    static func names(_ data: Data, kind: Kind = .update) throws -> [String] {
        let input = Array(data)
        var reader = try TelegramRustReader(update: telegram_screen_updates_archive_names(kind.code, input, input.count).bytes)
        guard let count = reader.items(of: 4) else { throw invalidUpdateReply }
        return try (0 ..< count).map { _ in
            guard let name = reader.string() else { throw invalidUpdateReply }
            return name
        }
    }
}
