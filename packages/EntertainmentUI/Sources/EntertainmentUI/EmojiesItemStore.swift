import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

struct EmojiesItem: Equatable {
    struct Flags: OptionSet {
        let rawValue: UInt8
        static let premium = Flags(rawValue: 1 << 0)
        static let customEmoji = Flags(rawValue: 1 << 1)
        static let animatedSticker = Flags(rawValue: 1 << 2)
        static let bundle = Flags(rawValue: 1 << 3)
        static let labelIsStickerText = Flags(rawValue: 1 << 4)
        static let template = Flags(rawValue: 1 << 5)
    }

    let fileId: MediaId
    let collectionId: ItemCollectionId?
    let flags: Flags
    let label: String
    let attached: StickerPackItem?

    init(_ item: StickerPackItem) {
        self.init(accessor: item, collectionId: nil, attached: true)
    }

    init(file: TelegramMediaFile) {
        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 0), file: file, indexKeys: [])
        self.init(accessor: item, collectionId: nil, attached: true, bundle: file.mimeType.hasPrefix("bundle"))
    }

    init(light item: StickerPackItem, collectionId: ItemCollectionId) {
        self.init(accessor: item, collectionId: collectionId, attached: false)
    }

    private init(accessor item: StickerPackItem, collectionId: ItemCollectionId?, attached: Bool, bundle: Bool = false) {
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

    var isPremium: Bool { flags.contains(.premium) }
    var isCustomEmoji: Bool { flags.contains(.customEmoji) }
    var isAnimatedSticker: Bool { flags.contains(.animatedSticker) }
    var isBundle: Bool { flags.contains(.bundle) }
    var stickerText: String? { flags.contains(.labelIsStickerText) ? label : nil }
    var customText: String? { flags.contains(.labelIsStickerText) || label.isEmpty ? nil : label }
    var key: String { "\(fileId.namespace)_\(fileId.id)" }

    private static let shape = LoomShape.builder([
        "id", "customText", "stickerText", "giftColors", "isAnimatedSticker", "isBundle", "isCustomEmoji", "isPremium", "isTemplate",
    ])

    func record(giftColors: [Value]? = nil) -> Value {
        Self.shape.make(
            .string(key), customText.map(Value.string) ?? .null, stickerText.map(Value.string) ?? .null, giftColors.map(Value.list) ?? .null,
            .bool(isAnimatedSticker), .bool(isBundle), .bool(isCustomEmoji), .bool(isPremium), .bool(flags.contains(.template))
        )
    }

    func stickerPackItem(_ file: TelegramMediaFile) -> StickerPackItem {
        attached ?? StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: file.fileId.id), file: file, indexKeys: [])
    }

    static func parseKey(_ key: String) -> MediaId? {
        guard let separator = key.firstIndex(of: "_"), let namespace = Int32(key[..<separator]), let id = Int64(key[key.index(after: separator)...]) else {
            return nil
        }
        return MediaId(namespace: namespace, id: id)
    }
}

typealias EmojiesFileResolver = LoomMediaBatch<ItemCollectionId, MediaId, TelegramMediaFile>

extension LoomMediaBatch where Group == ItemCollectionId, Key == MediaId, Item == TelegramMediaFile {
    func file(for item: EmojiesItem) -> TelegramMediaFile? {
        item.attached?.file._parse() ?? self.item(item.fileId)
    }

    func resolve(_ item: EmojiesItem, _ completion: @escaping (TelegramMediaFile) -> Void) -> Disposable? {
        if let attached = item.attached { completion(attached.file._parse()); return nil }
        guard let pack = item.collectionId, let cancel = resolve(item.fileId, in: pack, completion: completion) else { return nil }
        return ActionDisposable { Queue.mainQueue().justDispatch(cancel) }
    }

    func prefetch<S: Sequence>(_ items: S) where S.Element == EmojiesItem {
        for item in items where item.attached == nil {
            if let pack = item.collectionId { prefetch(item.fileId, in: pack) }
        }
    }
}

struct EmojiesInstalledView {
    let packs: [EmojiesPack]
    let lists: EmojiesLoomSession.Lists
}
