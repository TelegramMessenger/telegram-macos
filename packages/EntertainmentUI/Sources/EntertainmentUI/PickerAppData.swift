import Foundation
import InAppSettings
import InputView
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramUtils

public enum EntertainmentHooks {
    public static var packItems: (TelegramEngine, @escaping ((EngineItemCollectionId) -> [StickerPackItem]) -> Void) -> Signal<Void, NoError> = { _, read in .single(read { _ in [] }) }
    public static var emojiPackContents: (TelegramEngine, EngineItemCollectionId, Int) -> Signal<[StickerPackItem], NoError> = { _, _, _ in .single([]) }
    public static var installedEmoji: (TelegramEngine, [String]) -> Signal<[StickerPackItem], NoError> = { _, _ in .single([]) }
    public static var emojiPacks: (TelegramEngine, [Int32]) -> Signal<([(info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])], [(Int32, [EngineCodableEntry])]), NoError> = { _, _ in .single(([], [])) }
    public static var stickerPage: (TelegramEngine, Int32, EngineItemCollectionId, StickerPackItem, Set<Int64>, Int) -> Signal<[Int64: TelegramMediaFile], NoError> = { _, _, _, _, _, _ in .single([:]) }
}

enum PickerEmojiData {
    typealias Group = (StickerPackCollectionInfo, [StickerPackItem])
    typealias Lists = (media: [String: [RecentMediaItem]], reactions: [String: [RecentReactionItem]], gifts: [RecentStarGiftItem])
    typealias Pack = (info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])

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

    static func localEmoji(_ query: String) -> [String] {
        let alias = ":\(query.replacingOccurrences(of: " ", with: "_")):"
        let expanded = ChatTextInputState(inputText: alias, selectionRange: 0 ..< 0, attributes: []).expandingEmojiShortcuts(handle: emojiShortcutsHandle).inputText
        return query.isEmpty || query.contains(":") || expanded.contains(":") || alias.unicodeScalars.contains { $0.properties.isWhitespace || $0 == "\u{200B}" } ? [] : [expanded]
    }

    static func observeKeywords(_ context: any AccountContextProtocol, query: String, update: @escaping (Value) -> Void) -> () -> Void {
        let local = localEmoji(query)
        let initial: Signal<[String], NoError> = local.isEmpty ? .complete() : .single(local)
        let live = query.isEmpty ? .single([]) : (keywords(context, query: query) |> delay(0.15, queue: .mainQueue()))
        return (initial |> then(live |> map { $0.isEmpty ? local : $0 }) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { values in
            update(query.isEmpty ? .null : ["query": .string(query), "values": .list(values.map(Value.string))])
        }).dispose
    }

    static func orderedMedia(_ engine: TelegramEngine, listId: Int32) -> Signal<[RecentMediaItem], NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.OrderedLists.ListItems(collectionId: listId))
        |> map { $0.compactMap { $0.contents.get(RecentMediaItem.self) } }
    }

    static func setFocusIntentStatus(_ fileId: Int64, engine: TelegramEngine) {
        #if DEBUG
        if #available(macOS 13, *) {
            _ = updateSomeSettingsInteractively(engine: engine) { settings in
                var updated = settings
                updated.focusIntentStatusActive = fileId
                return updated
            }.startStandalone()
        }
        #endif
    }

    static func lists(_ stored: [(Int32, [EngineCodableEntry])]) -> Lists {
        var result: Lists = ([:], [:], [])
        for (id, items) in stored {
            guard let name = orderedListIds.first(where: { $0.value == id })?.key else { continue }
            switch name {
            case "uniqueStarGifts": result.gifts = items.compactMap { $0.get(RecentStarGiftItem.self) }
            case "recentReactions", "topReactions", "defaultTagReactions": result.reactions[name] = items.compactMap { $0.get(RecentReactionItem.self) }
            default: result.media[name] = items.compactMap { $0.get(RecentMediaItem.self) }
            }
        }
        return result
    }

    static func packItems<T>(_ engine: TelegramEngine, _ read: @escaping ((EngineItemCollectionId) -> [StickerPackItem]) -> T) -> Signal<T, NoError> {
        Signal { subscriber in
            var result: T?
            return EntertainmentHooks.packItems(engine) { result = read($0) }.start(next: { if let result { subscriber.putNext(result) } }, completed: subscriber.putCompletion)
        }
    }

    static func installedEmoji(_ engine: TelegramEngine, tokens: [String]) -> Signal<[StickerPackItem], NoError> {
        tokens.isEmpty ? .single([]) : EntertainmentHooks.installedEmoji(engine, tokens)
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

    static func loadFiles(_ engine: TelegramEngine) -> ([EngineItemCollectionId: Set<EngineMedia.Id>], @escaping ([EngineMedia.Id: TelegramMediaFile]) -> Void) -> () -> Void {
        { requests, receive in
            (packItems(engine) { items -> [EngineMedia.Id: TelegramMediaFile] in
                var result: [EngineMedia.Id: TelegramMediaFile] = [:]
                for (collection, keys) in requests {
                    var remaining = keys
                    for item in items(collection) {
                        if remaining.remove(item.file.fileId) != nil { result[item.file.fileId] = item.file._parse() }
                        if remaining.isEmpty { break }
                    }
                }
                return result
            } |> deliverOnMainQueue).start(next: receive).dispose
        }
    }

    typealias CachedPack = (hash: Int32, first: EngineMedia.Id?, count: Int, limit: Int, filtered: Bool, items: [StickerPackItem])

    static func observeCollections(_ engine: TelegramEngine, cache: Atomic<[EngineItemCollectionId: CachedPack]>, names: [String], limit: Int?, templates: Bool) -> Signal<([Pack], Lists), NoError> {
        EntertainmentHooks.emojiPacks(engine, names.compactMap { orderedListIds[$0] }) |> mapToSignal { packs, ordered -> Signal<([Pack], Lists), NoError> in
            let lists = Self.lists(ordered)
            guard var remaining = limit else { return .single((packs, lists)) }
            return packItems(engine) { stored -> ([Pack], Lists) in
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
                            items = Array(stored(id).lazy.filter { !templates || $0.file.isCustomTemplateEmoji }.prefix(remaining))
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
