import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomStickerBrowser {
    public static func resourcePath(_ engine: TelegramEngine, _ file: TelegramMediaFile) -> Signal<String?, NoError> {
        let box = engine.account.postbox.mediaBox
        let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
        return Signal { subscriber in
            let work = DisposableSet()
            work.add(fetchedMediaResource(mediaBox: box, userLocation: .other, userContentType: .sticker, reference: reference).start())
            work.add((box.resourceData(file.resource) |> filter(\.complete) |> take(1)).start(next: {
                subscriber.putNext($0.storagePath)
                subscriber.putCompletion()
            }))
            return work
        }
    }

    public typealias Asset = (file: TelegramMediaFile?, emoji: Int64?, pending: Signal<TelegramMediaFile?, NoError>?)
    public typealias Lookup = (String, String, String) -> Asset?
    public typealias Grid = (queue: Queue, peer: Signal<PeerId, NoError>, blocked: () -> Bool,
        bind: (@escaping Lookup, @escaping (String) -> StickerPackReference?, [Peer]) -> Void,
        activity: (@escaping (PeerActivitySpace, Bool) -> Void) -> Void,
        avatar: (PeerId) -> String, featured: (Signal<[FeaturedStickerPackItem], NoError>, @escaping (Int, Bool, Bool) -> Void) -> () -> Void,
        categories: EmojiSearchCategories.Kind?, icons: (Signal<EmojiSearchCategories?, NoError>) -> Signal<[(EmojiSearchCategories.Group, String?)], NoError>,
        restriction: (@escaping (Int32?, Bool, Int64?) -> Void) -> () -> Void)
    public typealias Query = (category: EmojiSearchCategories.Group?, premium: Bool, packs: Bool, query: String?, delay: Double, remoteDelay: Double, keywords: (@escaping (String, Bool) -> Signal<[String], NoError>) -> Signal<([String], String), NoError>)
    public typealias Media = (query: (String, String) -> Query, previews: ([(Int, Int)], Int) -> [Int],
        resolve: (String, @escaping (TelegramMediaFile) -> Void) -> Void)
    private final class Page {
        static let capacity = 64
        let center: ItemCollectionViewEntryIndex
        let ids: Set<Int64>
        var initial: [Int64: TelegramMediaFile]?

        init(_ position: Int, _ id: ItemCollectionId, _ items: ArraySlice<StickerPackItem>, warm: Bool) {
            center = .init(collectionIndex: Int32(position), collectionId: id, itemIndex: items[items.startIndex + items.count / 2].index)
            ids = Set(items.map { $0.file.fileId.id })
            if warm { initial = Dictionary(items.map { ($0.file.fileId.id, $0.file._parse()) }, uniquingKeysWith: { first, _ in first }) }
        }
    }
    private final class Loaded {
        let page: Page
        let result = Promise<[Int64: TelegramMediaFile]>()
        var files: [Int64: TelegramMediaFile]?

        init(_ page: Page, _ engine: TelegramEngine) {
            self.page = page
            if let initial = page.initial {
                files = initial
                page.initial = nil
                result.set(.single(initial))
            } else {
                result.set(engine.stickerPage(page.center, page.ids, Page.capacity) |> deliverOnMainQueue |> map { [weak self] files in
                    self?.files = files
                    return files
                })
            }
        }
    }
    private struct Pack {
        let entry: ItemCollectionInfoEntry, info: StickerPackCollectionInfo, value: Value
        let positions: [Int64: Int], pages: [Page]
    }
    private let loaded = LoomMediaCache<ObjectIdentifier, Loaded>(capacity: 6)
    private var installedPacks: [String: Pack] = [:]
    private var files: [Int64: TelegramMediaFile] = [:], searchFiles: [Int64: TelegramMediaFile] = [:]
    private var references: [String: StickerPackReference] = [:], searchReferences: [String: StickerPackReference] = [:]

    @discardableResult
    private func load(_ page: Page, _ engine: TelegramEngine) -> Loaded {
        let id = ObjectIdentifier(page)
        return loaded.item(id) ?? loaded.store(Loaded(page, engine), for: id)
    }

    private func asset(_ engine: TelegramEngine, _ kind: String, _ section: String, _ key: String) -> Asset? {
        switch kind {
        case "prefetch":
            if let page = installedPacks[section]?.pages.first { load(page, engine) }
        case "t":
            guard let pack = installedPacks["pack." + section] else { return nil }
            switch key {
            case "resource": return (LoomAppDataRecords.stickerPackThumbnail(pack.info, topItem: nil, preview: true), nil, nil)
            case "fileId": return (nil, pack.info.thumbnailFileId, nil)
            case "firstItem": return ((pack.entry.firstItem as? StickerPackItem)?.file._parse(), nil, nil)
            default: return nil
            }
        case "c":
            guard let id = Int64(key) else { return nil }
            guard let pack = installedPacks[section] else { return (searchFiles[id] ?? files[id], nil, nil) }
            guard let index = pack.positions[id] else { return nil }
            let page = index / Page.capacity
            if page > 0, index % Page.capacity < 12 { load(pack.pages[page - 1], engine) }
            if page + 1 < pack.pages.count, index % Page.capacity >= Page.capacity - 12 { load(pack.pages[page + 1], engine) }
            let current = load(pack.pages[page], engine)
            if let file = current.files?[id] { return (file, nil, nil) }
            return (nil, nil, current.result.get() |> take(1) |> map { $0[id] })
        default: break
        }
        return nil
    }

    private struct PageResult {
        var files: [TelegramMediaFile] = [], references: [String: StickerPackReference] = [:]
        mutating func add(_ file: TelegramMediaFile, animated: Bool = false) -> Value {
            let token = files.count
            files.append(file)
            return item(file, token: token, animated: animated)
        }
    }

    private let grid: Grid, media: Media
    private let request = MetaDisposable(), prefetch = DisposableSet()
    private var staged: PageResult?, revision = 0, preloaded = Set<ItemCollectionId>()
    private let keywords: LoomEmojiWindow.Keywords
    public init(_ grid: Grid, _ media: Media, _ keywords: @escaping LoomEmojiWindow.Keywords) {
        self.grid = grid
        self.media = media
        self.keywords = keywords
    }
    deinit { request.dispose(); prefetch.dispose() }

    private static func key(_ id: ItemCollectionId) -> String { "\(id.namespace)_\(id.id)" }

    private static func item(_ file: TelegramMediaFile, token: Int? = nil, animated: Bool = false) -> Value {
        let hasSet = file.attributes.contains { if case .Sticker(_, .some, _) = $0 { return true }; return false }
        var fields = facts(TelegramMediaFile.Accessor(file), hasSet)
        if let token {
            fields["token"] = .int(token)
            if animated { fields["animated"] = .bool(file.isAnimatedSticker) }
        } else {
            fields["animatedSticker"] = .bool(file.isAnimatedSticker)
            fields["staticSticker"] = .bool(file.isStaticSticker)
        }
        return .record(fields)
    }

    private static func facts(_ file: TelegramMediaFile.Accessor, _ hasSet: Bool) -> LoomRecord {
        ["id": .string(String(file.fileId.id)), "premium": .bool(file.isPremiumSticker),
         "w": file.dimensions.map { .int(Int($0.width)) } ?? .null, "h": file.dimensions.map { .int(Int($0.height)) } ?? .null,
         "label": .string(file.stickerDisplayText ?? ""), "set": .bool(hasSet)]
    }

    private func installed(_ engine: TelegramEngine) -> Signal<[Pack], NoError> {
        let namespace = Namespaces.ItemCollection.CloudStickerPacks, store = engine.account.postbox
        let key: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        var cache: [ItemCollectionId: Pack] = [:]
        return store.combinedView(keys: [key]) |> mapToSignal { view in
            let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
            return store.transaction { transaction -> [Pack] in
                var packs: [Pack] = []
                for (i, entry) in entries.enumerated() {
                    guard let info = entry.info as? StickerPackCollectionInfo else { continue }
                    if let pack = cache[entry.id], pack.entry === entry { packs.append(pack); continue }
                    let files = transaction.getItemCollectionItems(collectionId: entry.id).compactMap { $0 as? StickerPackItem }
                    let cover: Value = ["resource": .bool(info.thumbnail != nil), "fileId": .bool(info.thumbnailFileId != nil), "firstItem": .bool(entry.firstItem is StickerPackItem)]
                    let value: Value = ["packId": .string(Self.key(info.id)), "title": .string(info.title), "shortName": .string(info.shortName),
                                        "cover": cover, "items": .list(files.map { .record(Self.facts($0.file, false)) })]
                    var positions: [Int64: Int] = [:]
                    for (index, item) in files.enumerated() where positions[item.file.fileId.id] == nil { positions[item.file.fileId.id] = index }
                    let pages = stride(from: 0, to: files.count, by: Page.capacity).map { start in
                        Page(i, entry.id, files[start..<min(start + Page.capacity, files.count)], warm: packs.isEmpty && start == 0)
                    }
                    packs.append(Pack(entry: entry, info: info, value: value, positions: positions, pages: pages))
                }
                cache = Dictionary(packs.map { ($0.entry.id, $0) }, uniquingKeysWith: { _, last in last })
                return packs
            }
        }
    }

    private func catalog(_ engine: TelegramEngine, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let grid = grid, store = engine.account.postbox, blocked = grid.blocked()
        let group = grid.peer |> mapToSignal { id -> Signal<(PeerSpecificStickerPackData, Peer)?, NoError> in
            guard id.toInt64() != 0 else { return .single(nil) }
            return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<(PeerSpecificStickerPackData, Peer)?, NoError> in
                guard let peer = peer?._asPeer() as? TelegramChannel, case .group = peer.info else { return .single(nil) }
                return engine.peers.peerSpecificStickerPack(peerId: id) |> map { ($0, peer) }
            }
        }
        let savedKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudSavedStickers)
        let recentKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudRecentStickers)
        let lists = store.combinedView(keys: [savedKey, recentKey])
        let stream = combineLatest(queue: grid.queue, lists, installed(engine), group)
        |> map { view, packs, group -> (Value, () -> Void) in
            let saved = (view.views[savedKey] as? OrderedItemListView)?.items ?? []
            let recent = (view.views[recentKey] as? OrderedItemListView)?.items ?? []
            var files: [Int64: TelegramMediaFile] = [:], refs: [String: StickerPackReference] = [:], peers: [Peer] = []
            func record(_ file: TelegramMediaFile) -> Value {
                if files[file.fileId.id] == nil { files[file.fileId.id] = file }
                return Self.item(file)
            }
            func remember(_ info: StickerPackCollectionInfo) {
                refs[Self.key(info.id)] = .id(id: info.id.id, accessHash: info.accessHash)
            }
            let favorites = saved.compactMap { $0.contents.get(SavedStickerItem.self).map { record($0.file._parse()) } }
            let recents = recent.compactMap { $0.contents.get(RecentMediaItem.self).map { record($0.media._parse()) } }
            var specific: Value = .null
            if let (data, peer) = group, let (accessor, items) = data.packInfo {
                let info = accessor._parse()
                remember(info)
                peers.append(peer)
                specific = ["packId": .string(Self.key(info.id)), "title": .string(info.title), "avatar": .string(grid.avatar(peer.id)),
                            "items": .list(items.compactMap { ($0 as? StickerPackItem).map { record($0.file._parse()) } })]
            }
            for pack in packs { remember(pack.info) }
            let value: Value = ["saved": saved.isEmpty ? .null : .list(favorites), "recent": recent.isEmpty ? .null : .list(recents),
                                "group": specific, "installed": .list(packs.map(\.value)), "premiumBlocked": .bool(blocked)]
            return (value, { [weak self] in
                guard let self else { return }
                self.installedPacks = Dictionary(packs.map { ("pack." + Self.key($0.entry.id), $0) }, uniquingKeysWith: { _, last in last })
                self.files = files
                self.references = refs
                if let page = packs.first?.pages.first, page.initial != nil { self.load(page, engine) }
                grid.bind({ [weak self] in self?.asset(engine, $0, $1, $2) }, { [weak self] in self?.reference($0) }, peers)
            })
        }
        return (stream |> deliverOnMainQueue).start(next: { value, bind in bind(); emit(LoomAppDataUpdate(value)) }).dispose
    }

    func start(_ engine: TelegramEngine, _ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        switch requestRead.fields {
        case .stickerGrid(let inputLive):
            guard inputLive else {
                loaded.reset()
                installedPacks.removeAll()
                files.removeAll()
                searchFiles.removeAll()
                return {}
            }
            grid.activity { engine.account.updateLocalInputActivity(peerId: $0, activity: .choosingSticker, isPresent: $1) }
            return catalog(engine, emit)
        case .featuredState(let inputLive):
            guard inputLive else { emit(LoomAppDataUpdate(["count": 0, "loaded": true, "unread": false])); return {} }
            return grid.featured(engine.loomReadSyncedFeaturedStickerPacks()) { count, loaded, unread in
                emit(LoomAppDataUpdate(["count": .int(count), "loaded": .bool(loaded), "unread": .bool(unread)]))
            }
        case .stickerRestriction:
            return grid.restriction { until, personal, price in
                let banned: Value = until.map { ["until": .int(Int($0)), "personal": .bool(personal)] } ?? .null
                emit(LoomAppDataUpdate(["banned": banned, "paidMessageStars": price.map { .int(Int($0)) } ?? .null]))
            }
        case .stickerCategories:
            guard let kind = grid.categories else { emit(LoomAppDataUpdate([])); return {} }
            return grid.icons(engine.stickers.emojiSearchCategories(kind: kind)).start(next: { groups in
                emit(LoomAppDataUpdate(.list(groups.map { group, icon in
                    ["id": .string(String(group.id)), "title": .string(group.title), "icon": .optionalString(icon),
                     "greeting": .bool(group.kind == .greeting), "premium": .bool(group.kind == .premium), "identifiers": .list(group.identifiers.map(Value.string))]
                })))
            }).dispose
        default: return {}
        }
    }

    private static func page(_ local: FoundStickerSets?, _ remote: FoundStickerSets?, _ related: ([FoundStickerItem], Bool),
                             _ premium: [TelegramMediaFile], _ category: Bool, _ limit: Int, _ media: Media) -> (Value, PageResult) {
        var result = PageResult(), groups: [ItemCollectionId: Int] = [:]
        let entries = limit > 0 ? (local?.entries ?? []) + (remote?.entries ?? []) : []
        let candidates = entries.enumerated().compactMap { index, entry -> (Int, Int)? in
            guard entry.item is StickerPackItem else { return nil }
            let key = entry.index.collectionId
            if groups[key] == nil { groups[key] = groups.count }
            return (groups[key] ?? 0, index)
        }
        let indices = media.previews(candidates, limit)
        func encode(_ sets: FoundStickerSets?, base: Int) -> Value {
            guard let sets else { return .null }
            let count = Value.int(sets.entries.count)
            guard limit > 0 else { return ["entryCount": count] }
            let infos = sets.infos.compactMap { _, raw, _, installed -> Value? in
                guard let info = raw as? StickerPackCollectionInfo else { return nil }
                let id = key(info.id)
                if result.references[id] == nil { result.references[id] = .id(id: info.id.id, accessHash: info.accessHash) }
                return ["packId": .string(id), "title": .string(info.title), "shortName": .string(info.shortName), "count": .int(Int(info.count)), "installed": .bool(installed)]
            }
            let previews = indices.compactMap { index -> Value? in
                guard sets.entries.indices.contains(index - base) else { return nil }
                let entry = sets.entries[index - base]
                guard let sticker = entry.item as? StickerPackItem else { return nil }
                return ["packId": .string(key(entry.index.collectionId)), "file": result.add(sticker.file._parse())]
            }
            return ["infos": .list(infos), "entries": .list(previews), "entryCount": count]
        }
        let value: Value = ["local": encode(local, base: 0), "remote": encode(remote, base: local?.entries.count ?? 0),
            "categorySearch": .bool(category), "relatedFinal": .bool(related.1), "relatedCount": .int(related.0.count),
            "related": .list(related.0.map { result.add($0.file, animated: true) }), "premium": .list(premium.map { result.add($0) })]
        return (value, result)
    }

    private func search(_ engine: TelegramEngine, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard case .searchStickers(let inputEvent, let inputGeneration, let inputQuery, let inputCategory, let inputPreviewLimit) = requestAction.fields else { return }
        let text = inputQuery, plan = media.query(text, inputCategory), queue = grid.queue, media = media
        let premium: Signal<[TelegramMediaFile], NoError> = plan.premium
            ? engine.loomReadOrderedMedia(listId: Namespaces.OrderedItemList.CloudPremiumStickers, limit: .max) |> map { $0.map { $0.media._parse() } } : .single([])
        let local: Signal<FoundStickerSets?, NoError>, remote: Signal<FoundStickerSets?, NoError>, related: Signal<([FoundStickerItem], Bool), NoError>
        if let category = plan.category {
            local = .single(nil)
            remote = .single(nil)
            related = engine.stickers.searchStickers(category: category) |> map { ($0.items, $0.isFinalResult) }
        } else if plan.packs {
            local = engine.stickers.searchStickerSets(query: text) |> map(Optional.some)
            remote = .single(nil) |> then(engine.stickers.searchStickerSetsRemotely(query: text) |> delay(plan.remoteDelay, queue: queue) |> map(Optional.some))
            related = plan.keywords(keywords) |> mapToSignal { emojis, language in
                engine.stickers.searchStickers(query: plan.query, emoticon: emojis, inputLanguageCode: language) |> map { ($0.items, $0.isFinalResult) }
            }
        } else {
            local = .single(nil)
            remote = .single(FoundStickerSets())
            related = .single(([], true))
        }
        let initial = Signal<([FoundStickerItem], Bool), NoError>.single(([], false)) |> then(related |> delay(plan.delay, queue: queue))
        let pages = combineLatest(queue: queue, local, remote, initial, premium)
            |> map { Self.page($0, $1, $2, $3, plan.category != nil, inputPreviewLimit, media) }
        request.set((pages |> deliverOnMainQueue).start(next: { [weak self] value, page in
            guard let self else { return }
            self.revision += 1
            self.staged = page
            call.send(inputEvent, [Value.int(inputGeneration), value, .int(self.revision)])
        }))
    }

    private func retain(_ engine: TelegramEngine, _ requestAction: LoomActionRequest) {
        guard case .retainStickerSearch(let inputRevision, let inputFiles, let inputPacks) = requestAction.fields else { return }
        guard inputRevision == revision, let page = staged else { return }
        staged = nil
        var files: [Int64: TelegramMediaFile] = [:], refs: [String: StickerPackReference] = [:]
        for token in inputFiles {
            guard let index = token.asInt, page.files.indices.contains(index) else { continue }
            let file = page.files[index]
            if files[file.fileId.id] == nil { files[file.fileId.id] = file }
        }
        for pack in inputPacks {
            guard let reference = page.references[pack.text] else { continue }
            refs[pack.text] = reference
            let parts = pack.text.split(separator: "_")
            guard parts.count == 2, let namespace = Int32(parts[0]), let number = Int64(parts[1]) else { continue }
            let id = ItemCollectionId(namespace: namespace, id: number)
            if preloaded.insert(id).inserted {
                prefetch.add(preloadedFeaturedStickerSet(network: engine.account.network, postbox: engine.account.postbox, id: id).start())
            }
        }
        searchFiles = files
        searchReferences = refs
    }

    func perform(_ engine: TelegramEngine, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .searchStickers: search(engine, requestAction, call)
        case .cancelStickerSearch: request.set(nil); staged = nil
        case .retainStickerSearch: retain(engine, requestAction)
        case .favoriteSticker(_, let mediaKey, _), .unfavoriteSticker(let mediaKey), .removeRecentSticker(let mediaKey):
            media.resolve(mediaKey) { file in
                if requestAction.operation == .removeRecentSticker {
                    engine.stickers.removeRecentlyUsedSticker(fileReference: .recentSticker(media: file))
                } else if requestAction.operation == .unfavoriteSticker {
                    _ = removeSavedSticker(postbox: engine.account.postbox, mediaId: file.fileId).start()
                } else if case .favoriteSticker(let event, _, let limit) = requestAction.fields {
                    let save = addSavedSticker(postbox: engine.account.postbox, network: engine.account.network, file: file, limit: limit)
                    _ = (save |> deliverOnMainQueue).start(error: { _ in call.send(event, [false]) }, completed: { call.send(event, [true]) })
                }
            }
        default: break
        }
    }

    private func reference(_ key: String) -> StickerPackReference? { references[key] ?? searchReferences[key] }

    func install(_ engine: TelegramEngine, _ key: String) -> Signal<String, NoError>? {
        guard let reference = reference(key) else { return nil }
        return engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
            |> filter { if case .result = $0 { return true }; return false } |> take(1)
            |> mapToSignal { result -> Signal<String, NoError> in
                guard case let .result(info, items, _) = result else { return .complete() }
                return engine.stickers.addStickerPackInteractively(info: info._parse(), items: items) |> map { _ in Self.key(info.id) }
            }
    }
}

private extension TelegramEngine {
    func stickerPage(_ center: ItemCollectionViewEntryIndex, _ ids: Set<Int64>, _ count: Int) -> Signal<[Int64: TelegramMediaFile], NoError> {
        let store = account.postbox
        return store.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [center.collectionId.namespace], aroundIndex: center, count: count + 2)
            |> take(1) |> mapToSignal { view -> Signal<[Int64: TelegramMediaFile], NoError> in
                var files: [Int64: TelegramMediaFile] = [:]
                for entry in view.entries where entry.index.collectionId == center.collectionId {
                    if let item = entry.item as? StickerPackItem, ids.contains(item.file.fileId.id) { files[item.file.fileId.id] = item.file._parse() }
                }
                if files.count == ids.count { return .single(files) }
                return store.transaction { transaction in
                    var result = files
                    for case let item as StickerPackItem in transaction.getItemCollectionItems(collectionId: center.collectionId) {
                        let id = item.file.fileId.id
                        if ids.contains(id), result[id] == nil { result[id] = item.file._parse() }
                    }
                    return result
                }
            }
    }
}
