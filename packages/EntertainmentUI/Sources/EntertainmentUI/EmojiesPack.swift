import LoomCore
import Postbox
import TelegramCore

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
