import Foundation
import FoundationUtils
import TelegramRust

public struct UpdateVersion: Comparable {
    private let parts: [Int]

    public init?(_ text: String) {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        var parts = fields.compactMap { $0.utf8.allSatisfy { (48 ... 57).contains($0) } ? Int($0) : nil }
        guard parts.count == fields.count else { return nil }
        while parts.count > 1, parts.last == 0 { parts.removeLast() }
        self.parts = parts
    }

    public static func < (left: UpdateVersion, right: UpdateVersion) -> Bool { left.parts.lexicographicallyPrecedes(right.parts) }
}

public struct UpdateItem: Equatable {
    public let build: String, version: String, system: String, url: URL, length: Int64, signature: Data
    public let isCritical: Bool, notes: String, minimumSystem: String

    public static var currentSystem: String {
        #if os(Windows)
        let system = "windows"
        #elseif os(Linux) || os(Android)
        let system = "linux"
        #else
        let system = "macos"
        #endif
        #if arch(arm64)
        return system + "-arm64"
        #else
        return system + "-x64"
        #endif
    }

    static var currentVersion: UpdateVersion? {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return UpdateVersion("\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
    }

    init?(_ enclosure: [String: String], notes: String, minimumSystem: String) {
        guard enclosure["forbidden"] != "true", let build = enclosure["sparkle:version"], UpdateVersion(build) != nil,
              let system = enclosure["sparkle:os"], let url = enclosure["url"].flatMap(URL.init(string:)),
              let length = enclosure["length"].flatMap(Int64.init), length > 0,
              let signature = enclosure["sparkle:edSignature"].flatMap({ Data(base64Encoded: $0) }), signature.count == 64 else { return nil }
        (self.build, self.system, self.url, self.length, self.signature) = (build, system, url, length, signature)
        version = enclosure["sparkle:shortVersionString"] ?? build
        isCritical = enclosure["critical"] == "true"
        (self.notes, self.minimumSystem) = (UpdateFeed.plainText(notes), minimumSystem)
    }

    static func newest(in items: [UpdateItem], system: String, installed: String, refused: Set<String>, systemVersion: UpdateVersion? = currentVersion) -> UpdateItem? {
        guard let installed = UpdateVersion(installed) else { return nil }
        let suitable = items.compactMap { item -> (item: UpdateItem, version: UpdateVersion)? in
            guard item.system == system, !refused.contains(item.build), let version = UpdateVersion(item.build), version > installed else { return nil }
            guard !item.minimumSystem.isEmpty else { return (item, version) }
            guard let minimum = UpdateVersion(item.minimumSystem), let systemVersion, minimum <= systemVersion else { return nil }
            return (item, version)
        }
        return suitable.max { $0.version < $1.version }?.item
    }
}

struct UpdateFeedReader {
    let items: [UpdateItem]

    init?(_ feed: Data) {
        let answer = telegram_update_feed_read(0, feed.isEmpty ? [0] : Array(feed), feed.count)
        guard let bytes = answer.bytes, let items = UpdateItem.feedRecords(bytes) else { return nil }
        self.items = items
    }
}

extension UpdateItem {
    static func feedRecords(_ bytes: [UInt8]) -> [UpdateItem]? {
        var cursor = 0
        func count(minimumBytes: Int = 1) -> Int? {
            guard bytes.count - cursor >= 4 else { return nil }
            let value = Int(UInt32(bytes[cursor]) | UInt32(bytes[cursor + 1]) << 8 | UInt32(bytes[cursor + 2]) << 16 | UInt32(bytes[cursor + 3]) << 24)
            cursor += 4
            return value <= (bytes.count - cursor) / minimumBytes ? value : nil
        }
        func string() -> String? {
            guard let length = count() else { return nil }
            defer { cursor += length }
            return String(validating: bytes[cursor..<(cursor + length)], as: UTF8.self)
        }
        guard let groups = count(minimumBytes: 12) else { return nil }
        var items: [UpdateItem] = []
        for _ in 0..<groups {
            guard let notes = string(), let minimum = string(), let enclosures = count(minimumBytes: 4) else { return nil }
            for _ in 0..<enclosures {
                guard let attributes = count(minimumBytes: 8) else { return nil }
                var fields: [String: String] = [:]
                for _ in 0..<attributes {
                    guard let key = string(), let value = string(), fields.updateValue(value, forKey: key) == nil else { return nil }
                }
                if let item = UpdateItem(fields, notes: notes, minimumSystem: minimum) { items.append(item) }
            }
        }
        return cursor == bytes.count ? items : nil
    }
}
