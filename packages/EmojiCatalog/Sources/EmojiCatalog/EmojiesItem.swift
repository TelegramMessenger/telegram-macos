import LoomCore
import TelegramCore

public struct EmojiesItem: Equatable {
    struct Flags: OptionSet {
        let rawValue: UInt8
        static let premium = Flags(rawValue: 1 << 0)
        static let customEmoji = Flags(rawValue: 1 << 1)
        static let animatedSticker = Flags(rawValue: 1 << 2)
        static let bundle = Flags(rawValue: 1 << 3)
        static let labelIsStickerText = Flags(rawValue: 1 << 4)
        static let template = Flags(rawValue: 1 << 5)
    }

    public let fileId: EngineMedia.Id
    public let collectionId: EngineItemCollectionId?
    let flags: Flags
    let label: String
    public let attached: StickerPackItem?

    public init(_ item: StickerPackItem) {
        self.init(accessor: item, collectionId: nil, attached: true)
    }

    public init(file: TelegramMediaFile) {
        let item = StickerPackItem(index: EngineItemCollectionItemIndex(index: 0, id: 0), file: file, indexKeys: [])
        self.init(accessor: item, collectionId: nil, attached: true, bundle: file.mimeType.hasPrefix("bundle"))
    }

    public init(light item: StickerPackItem, collectionId: EngineItemCollectionId) {
        self.init(accessor: item, collectionId: collectionId, attached: false)
    }

    private init(accessor item: StickerPackItem, collectionId: EngineItemCollectionId?, attached: Bool, bundle: Bool = false) {
        let file = item.file
        var flags: Flags = []
        if file.isPremiumEmoji { flags.insert(.premium) }
        if file.isCustomEmoji { flags.insert(.customEmoji) }
        if file.isAnimatedSticker { flags.insert(.animatedSticker) }
        if file.isCustomTemplateEmoji { flags.insert(.template) }
        if bundle { flags.insert(.bundle) }
        let label: String
        if let alt = file.customEmojiAlt {
            label = alt
        } else if let text = file.stickerDisplayText {
            label = text
            flags.insert(.labelIsStickerText)
        } else {
            label = ""
        }
        self.fileId = file.fileId
        self.collectionId = collectionId
        self.label = label
        self.flags = flags
        self.attached = attached ? item : nil
    }

    public var isPremium: Bool { flags.contains(.premium) }
    var stickerText: String? { flags.contains(.labelIsStickerText) ? label : nil }
    var customText: String? { flags.contains(.labelIsStickerText) || label.isEmpty ? nil : label }
    public var key: String { "\(fileId.namespace)_\(fileId.id)" }

    private static let shape = LoomShape.builder([
        "id", "customText", "stickerText", "giftColors", "isAnimatedSticker", "isBundle", "isCustomEmoji", "isPremium", "isTemplate",
    ])

    public func record(giftColors: [Value]? = nil) -> Value {
        Self.shape.make(
            .string(key), customText.map(Value.string) ?? .null, stickerText.map(Value.string) ?? .null, giftColors.map(Value.list) ?? .null,
            .bool(flags.contains(.animatedSticker)), .bool(flags.contains(.bundle)), .bool(flags.contains(.customEmoji)), .bool(isPremium), .bool(flags.contains(.template))
        )
    }

    public func stickerPackItem(_ file: TelegramMediaFile) -> StickerPackItem {
        attached ?? StickerPackItem(index: EngineItemCollectionItemIndex(index: 0, id: file.fileId.id), file: file, indexKeys: [])
    }

    public static func parseKey(_ key: String) -> EngineMedia.Id? {
        guard let separator = key.firstIndex(of: "_"), let namespace = Int32(key[..<separator]), let id = Int64(key[key.index(after: separator)...]) else {
            return nil
        }
        return EngineMedia.Id(namespace: namespace, id: id)
    }
}
