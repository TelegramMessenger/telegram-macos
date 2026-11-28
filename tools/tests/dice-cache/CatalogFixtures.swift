import Cocoa
import SwiftSignalKit

public typealias CloudDocumentMediaResource = MediaResource

extension MediaResource {
    convenience init(datacenterId: Int, fileId: Int64, accessHash: Int64, size: Int?, fileReference: Data, fileName: String?) {
        self.init(String(fileId))
    }
}

public struct MediaId {
    let namespace: Int
    let id: Int64
}

extension TelegramMediaFile: Equatable {
    public static func == (lhs: TelegramMediaFile, rhs: TelegramMediaFile) -> Bool { lhs === rhs }
    var stickerText: String? { nil }

    convenience init(fileId: MediaId, partialReference: Int?, resource: MediaResource, previewRepresentations: [Int], videoThumbnails: [Int], immediateThumbnailData: Data?, mimeType: String, size: Int?, attributes: [Int], alternativeRepresentations: [Int]) {
        self.init(id: resource.id.stringRepresentation)
    }

    func _parse() -> TelegramMediaFile { self }
}

public struct StickerPackItem {
    let file: TelegramMediaFile
    let symbol: String
    func getStringRepresentationsOfIndexKeys() -> [String] { [symbol] }
}

public enum LoadedStickerPack {
    case result(Int, [StickerPackItem], Bool)
    case fetching
    case none
}

public struct ItemCollectionId: Hashable {
    let namespace: Int32
    let id: Int64
}

public struct ItemCacheEntryId {
    let collectionId: Int8
    let key: ItemCollectionId
}

public final class StickerPackCollectionInfo {}

public final class CachedStickerPack {
    let info: Int?
    let items: [StickerPackItem]

    init(info: Int?, items: [StickerPackItem]) {
        self.info = info
        self.items = items
    }

    static func cacheKey(_ id: ItemCollectionId) -> ItemCollectionId { id }
}

public struct CachedItemEntry {
    let pack: CachedStickerPack
    func get<T>(_ type: T.Type) -> T? { pack as? T }
}

public final class Transaction {
    let packs: [ItemCollectionId: [StickerPackItem]]
    let hashes: [ItemCollectionId: Int32]
    let postbox: Postbox

    init(postbox: Postbox) {
        self.postbox = postbox
        self.packs = postbox.localPacks
        self.hashes = postbox.localHashes
    }

    func getItemCollectionInfo(collectionId: ItemCollectionId) -> AnyObject? { nil }
    func getItemCollectionItems(collectionId: ItemCollectionId) -> [Any] { [] }
    func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CachedItemEntry? {
        packs[id.key].map { CachedItemEntry(pack: CachedStickerPack(info: 0, items: $0)) }
    }
}

public enum StickerPackReference: Hashable {
    case animatedEmoji
    case premiumGifts
    case dice(String)
    case animatedEmojiAnimations
}

public struct ItemCollectionsView {}
public struct AvailableMessageEffects {}

public final class TelegramEngine {
    let stickers = EngineStickers()
}

public final class EngineStickers {
    var packs: [StickerPackReference: Signal<LoadedStickerPack, NoError>] = [:]

    func loadedStickerPack(reference: StickerPackReference, forceActualized: Bool) -> Signal<LoadedStickerPack, NoError> {
        packs[reference] ?? .single(.result(0, [], false))
    }

    func availableMessageEffects() -> Signal<AvailableMessageEffects?, NoError> { .single(nil) }
}

public struct AppConfiguration {
    let data: [String: Any]? = nil
    static let defaultValue = AppConfiguration()
}

public enum PreferencesKeys { static let appConfiguration = 0 }
public struct PreferencesEntry { func get<T>(_ type: T.Type) -> T? { nil } }
public struct PreferencesView { let values: [Int: PreferencesEntry] = [:] }

public final class Postbox {
    let mediaBox: MediaBox
    var localPacks: [ItemCollectionId: [StickerPackItem]] = [:]
    var localHashes: [ItemCollectionId: Int32] = [:]
    private(set) var transactions = 0
    var packReads = 0
    var hashReads = 0
    var withheldItems = Set<String>()

    init(mediaBox: MediaBox) { self.mediaBox = mediaBox }

    func transaction<T>(_ f: @escaping (Transaction) -> T) -> Signal<T, NoError> {
        return Signal { [weak self] subscriber in
            guard let self = self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            self.transactions += 1
            subscriber.putNext(f(Transaction(postbox: self)))
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }

    func itemCollectionsView(orderedItemListCollectionIds: [Int], namespaces: [Int], aroundIndex: Int?, count: Int) -> Signal<ItemCollectionsView, NoError> { .single(ItemCollectionsView()) }
    func preferencesView(keys: [Int]) -> Signal<PreferencesView, NoError> { .single(PreferencesView()) }
}

public enum Namespaces {
    enum Media { static let LocalFile = 0 }
    enum ItemCollection {
        static let CloudEmojiPacks = 0
        static let CloudIconChannelStatusEmoji = 1
        static let CloudAnimatedEmoji: Int32 = 3
        static let CloudAnimatedEmojiAnimations: Int32 = 9
    }
    enum CachedItemCollection {
        static let cachedStickerPacks: Int8 = 2
    }
    enum OrderedItemList {
        static let CloudRecentReactions = 0
        static let CloudTopReactions = 0
        static let CloudDefaultTagReactions = 0
        static let CloudFeaturedStatusEmoji = 0
        static let CloudRecentStatusEmoji = 0
        static let CloudUniqueStarGifts = 0
        static let CloudFeaturedBackgroundIconEmoji = 0
        static let CloudFeaturedChannelStatusEmoji = 0
    }
}

extension MediaResourceReference {
    static func standalone(resource: MediaResource) -> MediaResourceReference {
        MediaResourceReference(resource: resource, stickerPack: nil)
    }
}

extension String {
    var withoutColorizer: String { replacingOccurrences(of: "\u{FE0F}", with: "") }
}

let resourcesQueue = Queue(name: "DiceCatalogHarness")

func deliverOnResourceQueue<T, E>(_ signal: Signal<T, E>) -> Signal<T, E> {
    signal |> deliverOn(resourcesQueue)
}

struct StickerPackRead {
    let keys: Set<String>
    let hash: Int32?
    let items: [String: StickerPackItem]
}

func readStickerPack(transaction: Transaction, collectionId: ItemCollectionId, wanted: Set<String>) -> StickerPackRead? {
    guard let items = transaction.packs[collectionId] else {
        return nil
    }
    transaction.postbox.packReads += 1
    var keys = Set<String>()
    var found: [String: StickerPackItem] = [:]
    for item in items {
        let key = item.symbol.withoutColorizer
        keys.insert(key)
        if wanted.contains(key), !transaction.postbox.withheldItems.contains(key) {
            found[key] = item
        }
    }
    return StickerPackRead(keys: keys, hash: transaction.hashes[collectionId] ?? 0, items: found)
}

func readStickerPackHash(transaction: Transaction, collectionId: ItemCollectionId) -> Int32? {
    transaction.postbox.hashReads += 1
    guard transaction.packs[collectionId] != nil else {
        return nil
    }
    return transaction.hashes[collectionId] ?? 0
}
