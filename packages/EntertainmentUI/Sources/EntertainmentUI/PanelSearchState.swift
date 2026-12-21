import InputDataUI
import LoomCore
import TelegramCore

func panelSearchAppendingUnique<Item, Id: Hashable>(_ current: [Item], _ incoming: [Item], id: (Item) -> Id) -> [Item] {
    var seen = Set(current.map(id))
    var result = current
    for item in incoming where seen.insert(id(item)).inserted {
        result.append(item)
    }
    return result
}

enum PanelSearchKeys {
    case index([String])
    case label(custom: String?, sticker: String?)

    var record: [String: Value] {
        switch self {
        case let .index(keys):
            return ["keys": .list(keys.map(Value.string))]
        case let .label(custom, sticker):
            return ["customText": custom.map(Value.string) ?? .null, "stickerText": sticker.map(Value.string) ?? .null]
        }
    }
}

struct PanelEmojiSearch {
    private static let document = try? LoomScreenSource.bundled(id: "entertainment.emoji.search", bundle: .module).bundledDocument()
    let runtime: LoomRuntime
    private let hasKeys: Bool

    static func makeRuntime() -> LoomRuntime? {
        document.map { LoomRuntime(document: $0, trust: .app) }
    }

    init?(_ values: [String]) {
        guard let runtime = Self.makeRuntime() else { return nil }
        guard runtime.handle("searchKeys", [.list(values.map(Value.string))]) else { return nil }
        self.runtime = runtime
        self.hasKeys = !values.isEmpty
    }

    func installedSearch(_ values: [String], featuredKeys: [[String]?]) -> (tokens: [String], featured: [Int]) {
        let featured: [Value] = featuredKeys.enumerated().map { index, keys in
            ["index": .int(index), "keys": keys.map { .list($0.map(Value.string)) } ?? .null]
        }
        guard runtime.handle("prepareInstalledSearch", [.list(values.map(Value.string)), .list(featured)]) else { return ([], []) }
        let tokens = (runtime.value(of: "installedTokens")?.asList ?? []).compactMap(\.asString)
        let scanned = (runtime.value(of: "featuredScan")?.asList ?? []).compactMap { value -> Int? in
            guard let index = value.asInt, featuredKeys.indices.contains(index) else { return nil }
            return index
        }
        return (tokens, scanned)
    }

    static func statusSearchSources() -> [String] {
        guard let runtime = makeRuntime(), runtime.handle("describeStatusSearch") else { return [] }
        return (runtime.value(of: "searchSources")?.asList ?? []).compactMap(\.asString)
    }

    func matchingIndices<Item>(in items: [Item], windowed: Bool = false, fields: (Item) -> (keys: PanelSearchKeys, group: Bool)) -> [Int] {
        guard hasKeys else { return [] }
        var result: [Int] = []
        for start in stride(from: 0, to: items.count, by: 256) {
            let end = min(start + 256, items.count)
            let candidates: [Value] = (start ..< end).map { index in
                let candidate = fields(items[index])
                return .record(LoomRecord(candidate.keys.record.merging(["index": .int(index), "group": .bool(candidate.group)]) { $1 }))
            }
            guard runtime.handle("matchCandidates", [.list(candidates), .bool(windowed)]),
                  let indices = runtime.value(of: "matchedIndices")?.asList else { return [] }
            result.append(contentsOf: indices.compactMap { value in
                guard let index = value.asInt, (start ..< end).contains(index) else { return nil }
                return index
            })
        }
        return result
    }

    func uniqueIndices(_ ids: [String]) -> [Int] {
        guard runtime.handle("uniqueCandidates", [.list(ids.map(Value.string))]),
              let indices = runtime.value(of: "uniqueIndices")?.asList else { return [] }
        return indices.compactMap { value in
            guard let index = value.asInt, ids.indices.contains(index) else { return nil }
            return index
        }
    }
}

final class PanelSearchRouting {
    private let runtime = PanelEmojiSearch.makeRuntime()

    struct Request {
        enum Lane: String {
            case category
            case keyword
        }

        let lane: Lane?
        let customEmoji: Bool
        let loading: Bool
        let premium: Bool
        let packs: Bool
        let completeMatch: Bool
        let stickerQuery: String?
        let delay: Double
        let remoteDelay: Double

        init(_ value: LoomRecord?) {
            lane = value?["lane"]?.asString.flatMap(Lane.init(rawValue:))
            customEmoji = value?["custom"] == .bool(true)
            loading = value?["loading"] == .bool(true)
            premium = value?["premium"] == .bool(true)
            packs = value?["packs"] == .bool(true)
            completeMatch = value?["completeMatch"] == .bool(true)
            stickerQuery = value?["stickerQuery"]?.asString
            delay = value?["delay"]?.asFiniteDouble ?? 0
            remoteDelay = value?["remoteDelay"]?.asFiniteDouble ?? 0
        }
    }

    func categories(picker: String, mode: String) -> EmojiSearchCategories.Kind? {
        guard runtime?.handle("configureCategoryFeed", [.string(picker), .string(mode)]) == true else { return nil }
        switch runtime?.value(of: "categoryFeed")?.asString {
        case "emoji": return .emoji
        case "status": return .status
        case "avatar": return .avatar
        case "stickers": return .combinedChatStickers
        default: return nil
        }
    }

    func emoji(mode: String, query: String, hasCategory: Bool) -> Request {
        request("routeEmojiSearch", [.string(mode), .string(query), .bool(hasCategory)])
    }

    func stickers(query: String, category: EmojiSearchCategories.Group?, singleEmoji: Bool) -> Request {
        let kind = category.map { $0.kind == .premium ? "premium" : "category" } ?? ""
        return request("routeStickerSearch", [.string(query), .string(kind), .int(query.count), .bool(singleEmoji)])
    }

    func premium(query: String, category: String) -> Request {
        request("routePremiumSearch", [.string(query), .string(category)])
    }

    func stickerCategories(_ groups: [EmojiSearchCategories.Group], mode: String) -> [Int] {
        let values: [Value] = groups.enumerated().map { index, group in
            ["id": .string(String(group.id)), "index": .int(index), "greeting": .bool(group.kind == .greeting)]
        }
        guard runtime?.handle("registerStickerCategories", [.list(values), .string(mode)]) == true else { return [] }
        return (runtime?.value(of: "categoryIndices")?.asList ?? []).compactMap { value in
            guard let index = value.asInt, groups.indices.contains(index) else { return nil }
            return index
        }
    }

    static func stickerPreviews(_ items: [(pack: Int, index: Int)], limit: Int) -> [Int] {
        guard limit > 0, !items.isEmpty, let runtime = PanelEmojiSearch.makeRuntime() else { return [] }
        let records: [Value] = items.map { ["pack": .int($0.pack), "index": .int($0.index)] }
        guard runtime.handle("chooseStickerPreviews", [.list(records), .int(limit)]) else { return [] }
        return (runtime.value(of: "previewIndices")?.asList ?? []).compactMap(\.asInt)
    }

    private func request(_ event: String, _ args: [Value]) -> Request {
        guard let runtime else { return Request(nil) }
        runtime.set("request", .null)
        guard runtime.handle(event, args), case let .record(value)? = runtime.value(of: "request") else { return Request(nil) }
        return Request(value)
    }
}
