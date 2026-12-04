import Foundation
import LoomCore

struct ItemCollectionId: Hashable {
    let namespace: Int32 = 1
    let id: Int64
}

struct MediaId: Hashable {
    let id: Int64
}

struct PixelDimensions {
    let width: Int32
    let height: Int32
    var size: CGSize { CGSize(width: Int(width), height: Int(height)) }
}

struct TelegramMediaFile {
    let fileId: MediaId
    var isPremiumSticker = false
    var isAnimatedSticker = false
    var isStaticSticker = true
    var dimensions: PixelDimensions?
    var stickerText: String?
    var stickerReference: StickerPackReference?
    var id: MediaId? { fileId }
    func _parse() -> Self { self }
}

enum StickerPackReference {
    case id(id: Int64, accessHash: Int64)
}

struct StickerPackCollectionInfo {
    let id: ItemCollectionId
    let title: String
    var shortName = "cats"
    var count = 0
    let accessHash: Int64 = 1
    func _parse() -> Self { self }
}

struct Peer {
    let id = 42
}

enum LoomPeerAvatars {
    static func name(_ id: Int) -> String { "avatar:" + String(id) }
}

struct StickerPackItem {
    let file: TelegramMediaFile
}

struct PeerSpecificStickerPackData {
    let packInfo: (StickerPackCollectionInfo, [Any])?
}

struct ItemCollectionInfoEntry {
    let firstItem: Any? = nil
}

struct SavedStickerItem {
    let file: TelegramMediaFile
}

struct RecentMediaItem {
    let media: TelegramMediaFile
}

struct OrderedEntry {
    let contents: Contents

    struct Contents {
        let value: Any?
        func get<T>(_ type: T.Type) -> T? { value as? T }
    }
}

struct OrderedItemListView {
    var items: [OrderedEntry]
}

struct FoundStickerItem {
    let file: TelegramMediaFile
}

struct FoundStickerSets {
    struct Index {
        let collectionId: ItemCollectionId
    }

    struct Entry {
        let index: Index
        let item: Any
    }

    var infos: [(ItemCollectionId, Any, Int, Bool)] = []
    var entries: [Entry] = []
}

enum EntertainmentViewControllerMode: String {
    case common, selectAvatar, stories, intro
}

enum EmojiSearchCategories {
    struct Group {
        enum Kind { case premium, greeting, generic }
        let id: Int64
        let kind: Kind
        let title: String
        var identifiers: [String] = []
    }
}

typealias Group = EmojiSearchCategories.Group

extension Array {
    mutating func move(at index: Int, to destination: Int) {
        insert(remove(at: index), at: destination)
    }
}

extension StickerPanelRecords {
    enum Source { case file }
    struct InstalledPack {
        let entry = ItemCollectionInfoEntry()
        let info: StickerPackCollectionInfo
        let items: [Value]
    }

    static func thumbnail(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?) -> Source? { nil }
}

struct FixtureChat {
    struct Stars { let value: Int }
    let presentationSendPaidMessageStars: Stars?
}

struct NoticeContext {
    struct Limits { let stickers_faved_limit_premium: Int }
    let premiumLimits: Limits
    let window: ([Value]) -> Void
}

enum AppActions {
    enum Action { case featureShowPremiumLimit }
    enum Limit { case faveStickers }
    static func perform(_ action: Action, _ context: NoticeContext, _ limit: (Limit, Int?)) {}
}

func showModalText(for window: ([Value]) -> Void, text: String, title: String, callback: (Bool) -> Void) {
    window([.string(title), .string(text)])
}
