import Foundation
import InAppSettings
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum PickerEmojiData {
    typealias Group = (StickerPackCollectionInfo, [StickerPackItem])
    typealias Lists = (media: [String: [RecentMediaItem]], reactions: [String: [RecentReactionItem]], gifts: [RecentStarGiftItem])
    typealias Pack = (info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])

    static let emojiNamespace = Namespaces.ItemCollection.CloudEmojiPacks

    private static let orderedListIds: [String: Int32] = [
        "recentReactions": Namespaces.OrderedItemList.CloudRecentReactions,
        "topReactions": Namespaces.OrderedItemList.CloudTopReactions,
        "defaultTagReactions": Namespaces.OrderedItemList.CloudDefaultTagReactions,
        "featuredStatus": Namespaces.OrderedItemList.CloudFeaturedStatusEmoji,
        "recentStatus": Namespaces.OrderedItemList.CloudRecentStatusEmoji,
        "uniqueStarGifts": Namespaces.OrderedItemList.CloudUniqueStarGifts,
        "featuredChannelStatus": Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji,
        "featuredBackgroundIcon": Namespaces.OrderedItemList.CloudFeaturedBackgroundIconEmoji,
    ]

    static func keywords(_ context: any AccountContextProtocol, query: String, complete: Bool = false) -> Signal<[String], NoError> {
        InputSources.shared.searchEmoji(engine: context.engine, sharedContext: context.sharedContext, query: query, completeMatch: complete, checkPrediction: false)
    }

    static func observeKeywords(_ context: any AccountContextProtocol, query: String, update: @escaping (Value) -> Void) -> () -> Void {
        guard !query.isEmpty else {
            update(.null)
            return {}
        }
        return (keywords(context, query: query) |> distinctUntilChanged |> delay(0.15, queue: .mainQueue()) |> deliverOnMainQueue).start(next: { values in
            update(["query": .string(query), "values": .list(values.map(Value.string))])
        }).dispose
    }

    static func orderedMedia(_ postbox: Postbox, listId: Int32) -> Signal<[RecentMediaItem], NoError> {
        let key: PostboxViewKey = .orderedItemList(id: listId)
        return postbox.combinedView(keys: [key]) |> map { view in
            ((view.views[key] as? OrderedItemListView)?.items ?? []).compactMap { $0.contents.get(RecentMediaItem.self) }
        }
    }

    static func setFocusIntentStatus(_ fileId: Int64, postbox: Postbox) {
        #if DEBUG
        if #available(macOS 13, *) {
            _ = updateSomeSettingsInteractively(postbox: postbox) { settings in
                var updated = settings
                updated.focusIntentStatusActive = fileId
                return updated
            }.startStandalone()
        }
        #endif
    }

    static func lists(_ views: [OrderedItemListView]) -> Lists {
        var result: Lists = ([:], [:], [])
        for list in views {
            guard let name = orderedListIds.first(where: { $0.value == list.collectionId })?.key else { continue }
            switch name {
            case "uniqueStarGifts": result.gifts = list.items.compactMap { $0.contents.get(RecentStarGiftItem.self) }
            case "recentReactions", "topReactions", "defaultTagReactions":
                result.reactions[name] = list.items.compactMap { $0.contents.get(RecentReactionItem.self) }
            default: result.media[name] = list.items.compactMap { $0.contents.get(RecentMediaItem.self) }
            }
        }
        return result
    }

    static func contents(_ transaction: Transaction, _ id: EngineItemCollectionId, _ minimum: Int) -> [StickerPackItem] {
        let top = transaction.getOrderedItemListItem(
            collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks,
            itemId: FeaturedStickerPackItemId(id.id).rawValue
        )?.contents.get(FeaturedStickerPackItem.self)?.topItems ?? []
        return !top.isEmpty && top.count >= minimum ? top : transaction.getItemCollectionItems(collectionId: id).compactMap { $0 as? StickerPackItem }
    }

    static func installedEmoji(_ engine: TelegramEngine, tokens: [String]) -> Signal<[StickerPackItem], NoError> {
        guard !tokens.isEmpty else { return .single([]) }
        return engine.account.postbox.transaction { transaction in
            transaction.searchItemCollection(namespace: emojiNamespace, query: .any(tokens.map { ValueBoxKey($0) })).compactMap { $0 as? StickerPackItem }
        }
    }

    static func groupPack(_ engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<Group?, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.EmojiPack(id: peerId))
        |> mapToSignal { info -> Signal<Group?, NoError> in
            guard let info else { return .single(nil) }
            return engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                |> map { if case let .result(info, items, _) = $0 { return (info._parse(), items) }; return nil } |> take(1)
        }
    }

    static func packItems(_ engine: TelegramEngine, reference: StickerPackReference) -> Signal<[StickerPackItem], NoError> {
        engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> map {
            if case let .result(_, items, _) = $0 { return items }
            return []
        }
    }

    static func resourceData(_ engine: TelegramEngine, file: TelegramMediaFile) -> Signal<Data?, NoError> {
        engine.resources.data(resource: EngineMediaResource(file.resource)) |> map { $0.read() }
    }

    static func loadFiles(_ postbox: Postbox) -> ([EngineItemCollectionId: Set<EngineMedia.Id>], @escaping ([EngineMedia.Id: TelegramMediaFile]) -> Void) -> () -> Void {
        { requests, receive in
            (postbox.transaction { transaction -> [EngineMedia.Id: TelegramMediaFile] in
                var result: [EngineMedia.Id: TelegramMediaFile] = [:]
                for (collection, keys) in requests {
                    var remaining = keys
                    for case let item as StickerPackItem in transaction.getItemCollectionItems(collectionId: collection) {
                        if remaining.remove(item.file.fileId) != nil { result[item.file.fileId] = item.file._parse() }
                        if remaining.isEmpty { break }
                    }
                }
                return result
            } |> deliverOnMainQueue).start(next: receive).dispose
        }
    }

    typealias CachedPack = (hash: Int32, first: EngineMedia.Id?, count: Int, limit: Int, filtered: Bool, items: [StickerPackItem])

    static func observeCollections(
        _ postbox: Postbox,
        cache: Atomic<[EngineItemCollectionId: CachedPack]>,
        names: [String],
        limit: Int?,
        templates: Bool
    ) -> Signal<([Pack], Lists), NoError> {
        let infos = PostboxViewKey.itemCollectionInfos(namespaces: [emojiNamespace])
        let keys = names.compactMap { orderedListIds[$0].map { PostboxViewKey.orderedItemList(id: $0) } }
        return postbox.combinedView(keys: [infos] + keys) |> mapToSignal { view -> Signal<([Pack], Lists), NoError> in
            let lists = Self.lists(keys.compactMap { view.views[$0] as? OrderedItemListView })
            let entries = (view.views[infos] as? ItemCollectionInfosView)?.entriesByNamespace[emojiNamespace] ?? []
            let packs = entries.compactMap { entry -> Pack? in
                guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                return (info, entry.firstItem as? StickerPackItem, Int(entry.count), [])
            }
            guard var remaining = limit else { return .single((packs, lists)) }
            return postbox.transaction { transaction -> ([Pack], Lists) in
                var page = packs
                _ = cache.modify { previous in
                    var next: [EngineItemCollectionId: CachedPack] = [:]
                    for index in page.indices where remaining > 0 {
                        let (info, first, count, _) = page[index]
                        let id = info.id, firstId = first?.file.fileId
                        let items: [StickerPackItem]
                        if let hit = previous[id], hit.hash == info.hash, hit.count == count, hit.first == firstId,
                           hit.filtered == templates, hit.limit >= remaining || hit.items.count < hit.limit {
                            items = Array(hit.items.prefix(remaining))
                            next[id] = hit
                        } else {
                            let all = transaction.getItemCollectionItems(collectionId: id)
                            items = Array(all.lazy.compactMap { $0 as? StickerPackItem }.filter { !templates || $0.file.isCustomTemplateEmoji }.prefix(remaining))
                            next[id] = (info.hash, firstId, count, remaining, templates, items)
                        }
                        page[index].items = items
                        remaining -= items.count
                    }
                    return next
                }
                return (page, lists)
            }
        }
    }
}
