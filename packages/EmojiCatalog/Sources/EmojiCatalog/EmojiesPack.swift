import LoomCore
import Postbox
import TelegramCore

public struct EmojiesPack: Equatable {
    public enum Kind: String {
        case group
        case installed
        case featured
    }

    public let kind: Kind
    public let info: StickerPackCollectionInfo
    public let items: [EmojiesItem]
    public let first: StickerPackItem?

    public init(kind: Kind, info: StickerPackCollectionInfo, items: [EmojiesItem], first: StickerPackItem?) {
        (self.kind, self.info, self.items, self.first) = (kind, info, items, first)
    }

    public init(group info: StickerPackCollectionInfo, _ items: [StickerPackItem]) {
        self.init(kind: .group, info: info, items: items.map { item in
            let file = item.file._parse()
            let attributes = file.attributes.map { attribute -> TelegramMediaFileAttribute in
                guard case let .CustomEmoji(_, isSingleColor, alt, packReference) = attribute else { return attribute }
                return .CustomEmoji(isPremium: false, isSingleColor: isSingleColor, alt: alt, packReference: packReference)
            }
            return EmojiesItem(StickerPackItem(index: item.index, file: file.withUpdatedAttributes(attributes), indexKeys: item.indexKeys))
        }, first: nil)
    }

    public static func ==(lhs: EmojiesPack, rhs: EmojiesPack) -> Bool {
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

public final class EmojiesPackRecords {
    private typealias Entry = (pack: EmojiesPack, value: Value, keys: [Set<String>])
    private var entries: [String: Entry] = [:]

    public init() {}

    public func update(_ packs: [EmojiesPack]) -> (values: [Value], candidates: [(StickerPackItem, Set<String>)]) {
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

public let stickerPackNamespaces = ["stickers": Namespaces.ItemCollection.CloudStickerPacks, "masks": Namespaces.ItemCollection.CloudMaskPacks, "emoji": Namespaces.ItemCollection.CloudEmojiPacks]

public extension StickerPackCollectionInfo {
    var kind: String { stickerPackNamespaces.first { $0.value == id.namespace }?.key ?? "stickers" }

    func thumbnailFile(topItem: StickerPackItem? = nil, preview: Bool = false) -> TelegramMediaFile? {
        guard let thumbnail else { return topItem?.file._parse() }
        return TelegramMediaFile(
            fileId: MediaId(namespace: 0, id: id.id),
            partialReference: nil,
            resource: thumbnail.resource,
            previewRepresentations: [thumbnail],
            videoThumbnails: [],
            immediateThumbnailData: preview ? immediateThumbnailData : nil,
            mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker",
            size: nil,
            attributes: [
                .FileName(fileName: preview && thumbnail.typeHint == .video ? "webm-preview" : "sticker.tgs"),
                .Sticker(displayText: "", packReference: .id(id: id.id, accessHash: accessHash), maskData: nil),
            ],
            alternativeRepresentations: []
        )
    }
}
