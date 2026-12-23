import InlineStickerLayer
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

struct EmojiesInstalledView {
    let packs: [EmojiesPack]
    let lists: EmojiesLoomSession.Lists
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
