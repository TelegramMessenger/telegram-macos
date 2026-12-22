import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomEmojiWindow {
    public typealias Page = (Bool, [TelegramMediaFile], FoundStickerSets, EmojiSearchContext)
    public typealias Group = (StickerPackCollectionInfo, [StickerPackItem])
    public typealias Keywords = (String, Bool) -> Signal<[String], NoError>
    public typealias Files = ([ItemCollectionId: Set<MediaId>], @escaping ([MediaId: TelegramMediaFile]) -> Void) -> () -> Void
    public typealias Lists = (media: [String: [RecentMediaItem]], reactions: [String: [RecentReactionItem]], gifts: [RecentStarGiftItem])
    public typealias Pack = (info: StickerPackCollectionInfo, first: StickerPackItem?, count: Int, items: [StickerPackItem])
    public typealias Collections = (observe: ([String], Int?, Bool) -> Signal<([Pack], Lists), NoError>,
        contents: (ItemCollectionId) -> Signal<[StickerPackItem], NoError>, data: (TelegramMediaFile) -> Signal<Data?, NoError>,
        thumbnail: (StickerPackCollectionInfo) -> TelegramMediaFile?)
    public typealias Feed = (collections: Collections, files: Files, group: (PeerId) -> Signal<Group?, NoError>, recent: () -> Signal<RecentUsedEmoji, NoError>,
        featured: () -> Signal<[FeaturedStickerPackItem], NoError>, categories: (EmojiSearchCategories.Kind) -> Signal<EmojiSearchCategories?, NoError>,
        effects: () -> Signal<AvailableMessageEffects?, NoError>, peer: () -> Signal<Peer?, NoError>,
        pack: (StickerPackReference) -> Signal<[StickerPackItem], NoError>)
    public typealias Binding = (observe: (LoomCall, Feed, @escaping (Value) -> Void) -> () -> Void,
        file: (String) -> MediaId?,
        resolve: (String, @escaping (TelegramMediaFile, Bool) -> Void) -> Void,
        pack: (String) -> (StickerPackCollectionInfo, [StickerPackItem]?, Int)?, language: () -> String,
        found: (Set<String>, [StickerPackItem], [TelegramMediaFile], FoundStickerSets) -> [String: Value])
    private var statusTask: MetaDisposable?
    private let binding: Binding
    private let keywords: Keywords
    private var results: EmojiSearchContext?
    public init(_ binding: Binding, _ keywords: @escaping Keywords) { self.binding = binding; self.keywords = keywords }

    func start(_ engine: TelegramEngine, _ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let files: Files = { requests, receive in
            (engine.account.postbox.transaction { transaction -> [MediaId: TelegramMediaFile] in
                var result: [MediaId: TelegramMediaFile] = [:]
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
        let feed: Feed = (Self.collections(engine), files, { id in
            engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.EmojiPack(id: id))
            |> mapToSignal { info -> Signal<Group?, NoError> in
                guard let info else { return .single(nil) }
                return engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                    |> map { if case let .result(info, items, _) = $0 { return (info._parse(), items) }; return nil } |> take(1)
            }
        }, { recentUsedEmoji(postbox: engine.account.postbox) }, { engine.account.viewTracker.featuredEmojiPacks() },
        { engine.stickers.emojiSearchCategories(kind: $0) }, { engine.stickers.availableMessageEffects() },
        { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId)) |> map { $0?._asPeer() } },
        { reference in
            engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> map {
                if case let .result(_, items, _) = $0 { return items }
                return []
            }
        })
        return binding.observe(call, feed) { emit(LoomAppDataUpdate($0)) }
    }

    static func keywords(_ search: Keywords, _ query: String, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard !query.isEmpty else { emit(.emptyUpdate); return {} }
        return (search(query, false) |> distinctUntilChanged |> delay(0.15, queue: .mainQueue()) |> deliverOnMainQueue).start(next: { values in
            emit(LoomAppDataUpdate(["query": .string(query), "values": .list(values.map(Value.string))]))
        }).dispose
    }

    func search(_ engine: TelegramEngine, _ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if case let .emojiKeywords(query) = requestRead.fields { return Self.keywords(keywords, query, emit) }
        guard case let .emojiFound(query, values, tokens, remote) = requestRead.fields, !query.isEmpty || !values.isEmpty else { emit(.emptyUpdate); return {} }
        let page = remote ? Self.search(engine, query.isEmpty ? nil : query, values, query.isEmpty ? "" : binding.language()) |> map(Optional.some) : .single(nil)
        return combineLatest(queue: .mainQueue(), Self.installed(engine, tokens), page).start(next: { [weak self] installed, page in
            guard let self else { return }
            results = page?.3
            let found = binding.found(Set(tokens), installed, page?.1 ?? [], page?.2 ?? FoundStickerSets())
            emit(LoomAppDataUpdate(.record(LoomRecord(found.merging([
                "query": .string(query), "values": .list(values.map(Value.string)), "loading": .bool(page?.0 ?? false), "more": .bool(page != nil),
            ]) { $1 }))))
        }).dispose
    }

    private static func search(_ engine: TelegramEngine, _ query: String?, _ values: [String], _ languageCode: String) -> Signal<Page, NoError> {
        let context = engine.stickers.emojiSearchContext(query: query, emoticon: values, inputLanguageCode: languageCode)
        let packs: Signal<(FoundStickerSets, Bool), NoError>
        if let query = query, !query.isEmpty {
            let remote = Signal<FoundStickerSets, NoError> { subscriber in
                var receivedResult = false
                return engine.stickers.searchEmojiSetsRemotely(query: query).start(next: { result in
                    receivedResult = true
                    subscriber.putNext(result)
                }, completed: {
                    if !receivedResult {
                        subscriber.putNext(FoundStickerSets())
                    }
                    subscriber.putCompletion()
                })
            }
            packs = engine.stickers.searchEmojiSets(query: query) |> mapToSignal { local in
                return .single((local, true)) |> then(remote |> map { (local.merge(with: $0), false) })
            }
        } else {
            packs = .single((FoundStickerSets(), false))
        }
        return combineLatest(context.state, packs) |> map { [context] emoji, packs in
            return (emoji.isLoadingMore || packs.1, emoji.items, packs.0, context)
        }
    }

    func setStatus(_ engine: TelegramEngine, _ hooks: LoomAppDataAccountHooks, _ id: String, _ event: String, _ call: LoomCall) {
        binding.resolve(id) { [weak self] file, premium in
            guard let self, premium, file.isCustomEmoji, statusTask == nil, !call.isCancelled else { return }
            let task = MetaDisposable()
            statusTask = task
            let signal = Signal<Value?, NoError> { subscriber in
                _ = engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: nil)
                    .startStandalone(error: { _ in subscriber.putNext(.bool(false)) }, completed: { subscriber.putNext(.bool(true)) })
                return EmptyDisposable
            }
            let request = signal |> take(1) |> deliverOnMainQueue |> afterDisposed { [weak self, weak task] in
                Queue.mainQueue().justDispatch {
                    guard let self, let task, self.statusTask === task else { return }
                    self.statusTask = nil
                }
            }
            task.set(hooks.pending(request, call).start(next: { [weak self, weak task] success in
                guard let self, let task, self.statusTask === task else { return }
                self.statusTask = nil
                if let success, !call.isCancelled { call.send(event, [success]) }
            }))
            call.onCancel { [weak task] in task?.dispose() }
        }
    }

    static func perform(_ engine: TelegramEngine, _ window: LoomEmojiWindow?, _ requestAction: LoomActionRequest) {
        let store = engine.account.postbox
        switch requestAction.fields {
        case .moreEmoji: window?.results?.loadMore()
        case .setSkinTone(let inputEmoji, let inputModifier, let inputRecentSource):
            func text(_ value: Value) -> String? { value.asString.flatMap { $0.isEmpty ? nil : $0 } }
            _ = modifySkinEmoji(inputEmoji, modifier: text((inputModifier.map(Value.string) ?? .null)), recentEmoji: text((inputRecentSource.map(Value.string) ?? .null)), postbox: store).startStandalone()
        case .forgetEmoji(let inputSource): _ = removeUsedEmoji(inputSource, postbox: store).startStandalone()
        case .forgetAnimatedEmoji(let inputItemId), .setFocusEmoji(let inputItemId):
            guard let file = window?.binding.file(inputItemId) else { return }
            if requestAction.operation == .forgetAnimatedEmoji {
                _ = removeAnimatedUsedEmoji(file, postbox: store).startStandalone()
            } else {
                #if DEBUG
                if #available(macOS 13, *) {
                    _ = updateSomeSettingsInteractively(postbox: store) { settings in
                        var result = settings
                        result.focusIntentStatusActive = file.id
                        return result
                    }.startStandalone()
                }
                #endif
            }
        case .installSets(let inputIds):
            for key in inputIds {
                guard let (info, attached, minimum) = window?.binding.pack(key.text) else { continue }
                let items: Signal<[StickerPackItem], NoError>
                if let attached {
                    items = .single(attached)
                } else {
                    items = store.transaction { transaction -> [StickerPackItem] in
                        Self.contents(transaction, info.id, minimum)
                    } |> mapToSignal { cached -> Signal<[StickerPackItem], NoError> in
                        if !cached.isEmpty, cached.count >= minimum { return .single(cached) }
                        return engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                            |> filter { if case .fetching = $0 { return false }; return true } |> take(1)
                            |> map { if case let .result(_, full, _) = $0, full.count >= minimum { return full }; return [] }
                    }
                }
                _ = (items |> filter { !$0.isEmpty } |> mapToSignal { engine.stickers.addStickerPackInteractively(info: info, items: $0) }).startStandalone()
            }
        default: break
        }
    }
}

extension LoomEmojiWindow {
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

    private static var namespace: Int32 { Namespaces.ItemCollection.CloudEmojiPacks }

    private static func featured(_ transaction: Transaction, _ id: ItemCollectionId) -> [StickerPackItem] {
        transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks,
            itemId: FeaturedStickerPackItemId(id.id).rawValue)?.contents.get(FeaturedStickerPackItem.self)?.topItems ?? []
    }

    private static func contents(_ transaction: Transaction, _ id: ItemCollectionId, _ minimum: Int) -> [StickerPackItem] {
        let top = featured(transaction, id)
        return !top.isEmpty && top.count >= minimum ? top : transaction.getItemCollectionItems(collectionId: id).compactMap { $0 as? StickerPackItem }
    }

    private static func installed(_ engine: TelegramEngine, _ tokens: [String]) -> Signal<[StickerPackItem], NoError> {
        guard !tokens.isEmpty else { return .single([]) }
        return engine.account.postbox.transaction { transaction in
            transaction.searchItemCollection(namespace: namespace, query: .any(tokens.map { ValueBoxKey($0) })).compactMap { $0 as? StickerPackItem }
        }
    }

    private static func collections(_ engine: TelegramEngine) -> Collections {
        let box = engine.account.postbox
        typealias CachedPack = (hash: Int32, first: MediaId?, count: Int, limit: Int, filtered: Bool, items: [StickerPackItem])
        let cache = Atomic(value: [ItemCollectionId: CachedPack]())
        return ({ names, limit, templates in
            let infos = PostboxViewKey.itemCollectionInfos(namespaces: [namespace])
            let keys = names.compactMap { orderedListIds[$0].map { PostboxViewKey.orderedItemList(id: $0) } }
            return box.combinedView(keys: [infos] + keys) |> mapToSignal { view -> Signal<([Pack], Lists), NoError> in
                let lists = Self.lists(keys.compactMap { view.views[$0] as? OrderedItemListView })
                let entries = (view.views[infos] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
                let packs = entries.compactMap { entry -> Pack? in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    return (info, entry.firstItem as? StickerPackItem, Int(entry.count), [])
                }
                guard var remaining = limit else { return .single((packs, lists)) }
                return box.transaction { transaction -> ([Pack], Lists) in
                    var page = packs
                    _ = cache.modify { previous in
                        var next: [ItemCollectionId: CachedPack] = [:]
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
        }, { id in box.transaction { contents($0, id, 0) } },
        { file in engine.resources.data(resource: EngineMediaResource(file.resource)) |> map { $0.read() } },
        { LoomAppDataRecords.stickerPackThumbnail($0, topItem: nil, preview: true) })
    }
}
