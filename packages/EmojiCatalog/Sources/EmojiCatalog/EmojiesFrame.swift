import Colors
import LoomCore
import TelegramCore
import TelegramMediaImages

public struct EmojiesFrame {
    public var ready = false
    public var glyphs: [Int: [String]]?
    public var fields: [String: Value] = [:]
    public var candidates: [(StickerPackItem, Set<String>)] = []
    public private(set) var items: [EngineMedia.Id: EmojiesItem] = [:]
    public private(set) var packs: [String: EmojiesPack] = [:]
    public var gifts: [EngineMedia.Id: StarGift.UniqueGift] = [:]

    public init() {}

    public mutating func add(_ item: EmojiesItem, giftColors: [Value]? = nil) -> Value {
        items[item.fileId] = item
        return item.record(giftColors: giftColors)
    }

    public mutating func list(_ values: [EmojiesItem]) -> Value {
        .list(values.map { add($0) })
    }

    public mutating func files(_ values: [TelegramMediaFile]) -> Value {
        list(values.map { EmojiesItem(file: $0) })
    }

    public mutating func reaction(_ reaction: MessageReaction.Reaction, _ file: TelegramMediaFile.Accessor?, enabled: Bool = true) -> Value {
        let (kind, id): (String, String) = switch reaction {
        case let .builtin(emoji): ("builtin", emoji)
        case let .custom(fileId): ("custom", String(fileId))
        case .stars: ("stars", "")
        }
        return ["kind": .string(kind), "id": .string(id), "enabled": .bool(enabled), "item": file.map { add(EmojiesItem(file: $0._parse())) } ?? .null]
    }

    public mutating func reactions(_ values: [RecentReactionItem]) -> Value {
        .list(values.map { value in
            switch value.content {
            case let .builtin(emoji): return reaction(.builtin(emoji), nil)
            case let .custom(file): return reaction(.custom(file.fileId.id), file)
            case .stars: return reaction(.stars, nil)
            }
        })
    }

    public mutating func recentStatuses(_ values: [RecentMediaItem]?, isDefault: (TelegramMediaFile) -> Bool) -> Value {
        .list((values ?? []).map { value in
            let file = value.media._parse()
            return ["item": add(EmojiesItem(file: file)), "fromDefaultPack": .bool(isDefault(file))]
        })
    }

    public mutating func collectibles(_ values: [RecentStarGiftItem]) -> Value {
        .list(values.compactMap { value in
            guard let file = value.starGift.file else { return nil }
            let gift = gifts[file.fileId] ?? value.starGift
            gifts[file.fileId] = gift
            return add(EmojiesItem(file: file), giftColors: gift.backdrop?.map { .string($0.loomSRGBHex) })
        })
    }

    public mutating func recent(_ ids: [EngineMedia.Id], in packs: [EmojiesPack]) -> Value {
        let wanted = Set(ids), known = Dictionary(Self.itemsWithGroupLast(packs).filter { wanted.contains($0.fileId) }.map { ($0.fileId, $0) }, uniquingKeysWith: { $1 })
        return list(ids.compactMap { known[$0] })
    }

    public mutating func found(_ sets: FoundStickerSets) -> [String: Value] {
        let infos = sets.infos.compactMap { _, info, _, installed in (info as? StickerPackCollectionInfo).map { ($0, installed) } }
        let entries = sets.entries.compactMap { entry in (entry.item as? StickerPackItem).map { (entry.index.collectionId, $0) } }
        let packItems = Dictionary(grouping: entries, by: \.0)
        add(infos.map { info, _ in EmojiesPack(kind: .featured, info: info, items: (packItems[info.id] ?? []).map { EmojiesItem($0.1) }, first: nil) })
        return [
            "infos": .list(infos.map { ["id": .string(String($0.0.id.id)), "title": .string($0.0.title), "installed": .bool($0.1)] }),
            "entries": .list(entries.map { ["pack": .string(String($0.0.id)), "item": add(EmojiesItem($0.1))] }),
        ]
    }

    public mutating func add(_ values: [EmojiesPack]) {
        for item in Self.itemsWithGroupLast(values) { items[item.fileId] = item }
        for pack in values where packs[pack.key]?.items.isEmpty ?? true { packs[pack.key] = pack }
    }

    private static func itemsWithGroupLast(_ packs: [EmojiesPack]) -> [EmojiesItem] {
        (packs.filter { $0.kind != .group } + packs.filter { $0.kind == .group }).flatMap(\.items)
    }
}
