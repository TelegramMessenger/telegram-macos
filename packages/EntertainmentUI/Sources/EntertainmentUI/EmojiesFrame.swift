import InlineStickerLayer
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

struct EmojiesPack: Equatable {
    enum Kind: String {
        case group
        case installed
        case featured
    }

    let kind: Kind
    let info: StickerPackCollectionInfo
    let items: [EmojiesItem]
    let first: StickerPackItem?

    static func ==(lhs: EmojiesPack, rhs: EmojiesPack) -> Bool {
        lhs.kind == rhs.kind && lhs.info == rhs.info && lhs.first?.file.fileId == rhs.first?.file.fileId && lhs.items == rhs.items
    }

    var key: String { String(info.id.id) }

    var record: Value {
        [
            "id": .string(key), "kind": .string(kind.rawValue), "title": .string(info.title), "count": .int(Int(info.count)),
            "emojiPack": .bool(info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks), "hasPremium": .bool(items.contains(where: \.isPremium)),
            "thumbnail": .bool(info.thumbnail != nil), "thumbnailFile": info.thumbnailFileId.map { .string(String($0)) } ?? .null,
            "hasCover": .bool(first != nil), "first": items.isEmpty ? first.map { EmojiesItem($0).record() } ?? .null : .null,
            "items": .list(items.map { $0.record() }),
        ]
    }
}

final class EmojiesPackRecords {
    private typealias Entry = (pack: EmojiesPack, value: Value, keys: [Set<String>])
    private var entries: [String: Entry] = [:]

    func update(_ packs: [EmojiesPack]) -> (values: [Value], candidates: [(StickerPackItem, Set<String>)]) {
        var next: [String: Entry] = [:]
        var candidates: [(StickerPackItem, Set<String>)] = []
        let values = packs.map { pack -> Value in
            let key = pack.kind.rawValue + pack.key
            let entry: Entry
            if let cached = entries[key], cached.pack == pack {
                entry = cached
            } else {
                let keys = pack.items.compactMap { $0.attached.map { Set($0.getStringRepresentationsOfIndexKeys()) } }
                entry = (pack, pack.record, keys)
            }
            next[key] = entry
            candidates += zip(pack.items.compactMap(\.attached), entry.keys)
            return entry.value
        }
        entries = next
        return (values, candidates)
    }
}

struct EmojiesFrame {
    var ready = false
    var glyphs: [EmojiSegment: [String]]?
    var fields: [String: Value] = [:]
    var candidates: [(StickerPackItem, Set<String>)] = []
    private(set) var items: [MediaId: EmojiesItem] = [:]
    private(set) var packs: [String: EmojiesPack] = [:]
    private(set) var gifts: [MediaId: StarGift.UniqueGift] = [:]

    mutating func add(_ item: EmojiesItem, giftColors: [Value]? = nil) -> Value {
        items[item.fileId] = item
        return item.record(giftColors: giftColors)
    }

    mutating func list(_ values: [EmojiesItem]) -> Value {
        .list(values.map { add($0) })
    }

    mutating func files(_ values: [TelegramMediaFile]) -> Value {
        list(values.map { EmojiesItem(file: $0) })
    }

    mutating func media(_ values: [RecentMediaItem]?) -> Value {
        files((values ?? []).map { $0.media._parse() })
    }

    mutating func reaction(_ reaction: MessageReaction.Reaction, _ file: TelegramMediaFile.Accessor?, enabled: Bool = true) -> Value {
        let (kind, id): (String, String) = switch reaction {
        case let .builtin(emoji): ("builtin", emoji)
        case let .custom(fileId): ("custom", String(fileId))
        case .stars: ("stars", "")
        }
        return ["kind": .string(kind), "id": .string(id), "enabled": .bool(enabled), "item": file.map { add(EmojiesItem(file: $0._parse())) } ?? .null]
    }

    mutating func reactions(_ values: [RecentReactionItem]) -> Value {
        .list(values.map { value in
            switch value.content {
            case let .builtin(emoji): return reaction(.builtin(emoji), nil)
            case let .custom(file): return reaction(.custom(file.fileId.id), file)
            case .stars: return reaction(.stars, nil)
            }
        })
    }

    mutating func recentStatuses(_ values: [RecentMediaItem]?) -> Value {
        .list((values ?? []).map { value in
            let file = value.media._parse()
            return ["item": add(EmojiesItem(file: file)), "fromDefaultPack": .bool(isDefaultStatusesPackId(file.emojiReference))]
        })
    }

    mutating func collectibles(_ values: [RecentStarGiftItem]) -> Value {
        .list(values.compactMap { value in
            guard let file = value.starGift.file else { return nil }
            let gift = gifts[file.fileId] ?? value.starGift
            gifts[file.fileId] = gift
            return add(EmojiesItem(file: file), giftColors: gift.backdrop?.map { .string($0.loomSRGBHex) })
        })
    }

    mutating func add(_ values: [EmojiesPack]) {
        for pack in values {
            for item in pack.items { items[item.fileId] = item }
            if packs[pack.key]?.items.isEmpty ?? true { packs[pack.key] = pack }
        }
    }
}
