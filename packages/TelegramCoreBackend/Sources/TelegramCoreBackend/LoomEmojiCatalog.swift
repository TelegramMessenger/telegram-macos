import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomEmojiCatalog {
    typealias File = TelegramMediaFile
    public typealias Entry = (TelegramMediaFile, Bool, Bool)
    public typealias Groups = ([Entry], [Entry], Bool, [(TelegramMediaFile, StarGift.UniqueGift)], [TelegramMediaFile])
    public typealias Inputs = (selected: Int64?, premium: () -> Bool, now: () -> Int32, windowed: Bool, queue: Queue,
        views: Signal<ItemCollectionsView, NoError>, reactions: Signal<AvailableReactions?, NoError>, featuredDelay: Double,
        categories: EmojiSearchCategories.Kind?, groups: (LoomEmojiWindow.Lists, [TelegramMediaFile], AvailableReactions?, Bool) -> Groups)
    public typealias Selection = (keywordDelay: (String, String) -> Double?,
        matches: ([String], [(String, [String]?, TelegramMediaFile)]) -> [Int],
        bind: ([TelegramMediaFile]) -> Void, choose: (LoomCall, TelegramMediaFile, StarGift.UniqueGift?, Int32?, String) -> String?,
        copy: (TelegramMediaFile, ItemCollectionId?, String, Bool) -> Void)
    private struct Index {
        var files: [String: (File, ItemCollectionId?, Bool)] = [:], records: [String: Value] = [:]
        var packs: [String: (StickerPackCollectionInfo, [StickerPackItem])] = [:]
        var gifts: [MediaId: StarGift.UniqueGift] = [:], categories: [[String]] = []
        var search: [(String, [String]?, File)] = []

        mutating func add(_ group: String, _ entry: Entry, pack: ItemCollectionId? = nil, keys: [String]? = nil) -> Value {
            let (file, custom, clear) = entry, id = "\(group):\(file.fileId.namespace):\(file.fileId.id)"
            let item = File.Accessor(file)
            let value: Value = ["id": .string(id), "fileId": .string(String(file.fileId.id)), "customText": .optionalString(item.customEmojiAlt),
                                "stickerText": .optionalString(item.stickerDisplayText), "custom": .bool(item.stickerDisplayText == nil),
                                "reactionCustom": .bool(custom), "clear": .bool(clear)]
            files[id] = (file, pack, clear)
            records[id] = value
            if keys != nil || group == "statusSearch" { search.append((id, keys, file)) }
            return value
        }

        mutating func sets(_ view: ItemCollectionsView, _ featured: [FeaturedStickerPackItem]) -> [Value] {
            var items: [ItemCollectionId: [StickerPackItem]] = [:], result: [Value] = []
            for entry in view.entries {
                if let item = entry.item as? StickerPackItem { items[entry.index.collectionId, default: []].append(item) }
            }
            var seen = Set<ItemCollectionId>()
            func append(_ info: StickerPackCollectionInfo, _ files: [StickerPackItem], installed: Bool) {
                guard !files.isEmpty, seen.insert(info.id).inserted else { return }
                let key = String(info.id.id), id = "pack." + key
                if !installed { packs[key] = (info, files) }
                let values = files.map { add(id, ($0.file._parse(), false, false), pack: info.id, keys: $0.getStringRepresentationsOfIndexKeys()) }
                result.append(["id": .string(id), "title": .string(info.title), "installed": .bool(installed),
                               "hasPremium": .bool(files.contains { $0.file.isPremiumEmoji }), "items": .list(values)])
            }
            for (_, info, _) in view.collectionInfos {
                if let info = info as? StickerPackCollectionInfo { append(info, items[info.id] ?? [], installed: true) }
            }
            for pack in featured { append(pack.info._parse(), pack.topItems, installed: false) }
            return result
        }
    }

    private let input: Inputs, selection: Selection
    private let index = Promise<Index>()
    private var current = Index(), installing = Set<String>()
    private let keywords: LoomEmojiWindow.Keywords
    public init(_ input: Inputs, _ selection: Selection, _ keywords: @escaping LoomEmojiWindow.Keywords) {
        self.input = input
        self.selection = selection
        self.keywords = keywords
    }

    func start(_ engine: TelegramEngine, _ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let input = input, selection = selection
        if case let .emojiMatches(query, category) = requestRead.fields {
            emit(LoomAppDataUpdate(["loading": .bool(!query.isEmpty || !category.isEmpty), "items": []]))
            if query.isEmpty && category.isEmpty { return {} }
            let terms: Signal<[String]?, NoError> = selection.keywordDelay(query, category).map {
                keywords(query, false) |> distinctUntilChanged |> delay($0, queue: .mainQueue()) |> map(Optional.some)
            } ?? .single(nil)
            let matches = combineLatest(queue: input.queue, index.get(), terms) |> map { catalog, keywords -> Value in
                let keys = keywords ?? Int(category).flatMap { catalog.categories.indices.contains($0) ? catalog.categories[$0] : nil } ?? []
                let items = selection.matches(keys, catalog.search).compactMap { i in catalog.search.indices.contains(i) ? catalog.records[catalog.search[i].0] : nil }
                return ["loading": false, "items": .list(items)]
            }
            return (matches |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
        }
        let defaults: Signal<[File], NoError> = input.selected == nil ? .single([]) : engine.stickers.loadedStickerPack(reference: .iconStatusEmoji, forceActualized: false)
            |> map { result -> [File] in
                guard case let .result(_, items, _) = result else { return [] }
                return items.map { $0.file._parse() }
            } |> take(1)
        let featured = Signal<[FeaturedStickerPackItem], NoError>.single([]) |> then((.complete() |> delay(input.featuredDelay, queue: input.queue)) |> then(engine.account.viewTracker.featuredEmojiPacks()))
        let categories = input.categories.map { engine.stickers.emojiSearchCategories(kind: $0) } ?? .single(nil)
        let peer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId))
        let data = combineLatest(queue: input.queue, input.views, defaults, input.reactions, featured, categories, peer)
        |> map { view, defaults, reactions, featured, categories, me -> (Index, Value) in
            var catalog = Index()
            let premium = me?.isPremium ?? input.premium()
            let packs = catalog.sets(view, featured)
            let (recent, used, recentTab, gifts, searchable) = input.groups(LoomEmojiWindow.lists(view.orderedItemListsViews), defaults, reactions, premium)
            for (file, gift) in gifts where catalog.gifts[file.fileId] == nil { catalog.gifts[file.fileId] = gift }
            let primary = recent.map { catalog.add("recent", $0) }
            let secondary = used.map { catalog.add("recentlyUsed", $0) }
            let collectibles = gifts.map { catalog.add("collectibles", ($0.0, false, false)) }
            for file in searchable { _ = catalog.add("statusSearch", (file, false, false)) }
            let groups = (categories?.groups ?? []).enumerated().map { i, group -> Value in
                catalog.categories.append(group.identifiers)
                return ["id": .string(String(i)), "title": .string(group.title), "identifiers": .list(group.identifiers.map(Value.string))]
            }
            var focus = false
            #if DEBUG
            if #available(macOS 13, *) { focus = true }
            #endif
            let status = input.selected != nil
            return (catalog, ["ready": true, "premium": .bool(premium), "selectedId": input.selected.map { .string(String($0)) } ?? .null,
                "recentTab": .bool(recentTab), "focusFilter": .bool(focus), "expirationDate": status ? me?._asPeer().emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null : .null,
                "now": status ? .int(Int(input.now())) : .null, "recent": .list(primary), "recentlyUsed": status ? .null : .list(secondary),
                "collectibles": .list(collectibles), "packs": .list(packs), "categories": .list(groups)])
        }
        return (data |> deliverOnMainQueue).start(next: { [weak self] index, value in
            self?.current = index
            selection.bind(index.files.values.map { $0.0 })
            self?.index.set(.single(index))
            emit(LoomAppDataUpdate(value))
        }).dispose
    }

    func perform(_ engine: TelegramEngine, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        if case let .installSets(keys) = requestAction.fields {
            for key in keys {
                guard let (info, preview) = current.packs[key.text], input.premium() || !preview.contains(where: { $0.file.isPremiumEmoji }),
                      installing.insert(key.text).inserted else { continue }
                let items: Signal<[StickerPackItem], NoError> = input.windowed ? engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                    |> filter { if case .fetching = $0 { return false }; return true } |> take(1)
                    |> map { if case let .result(_, files, _) = $0, files.count >= preview.count { return files }; return [] } : .single(preview)
                _ = (items |> filter { !$0.isEmpty } |> mapToSignal { engine.stickers.addStickerPackInteractively(info: info, items: $0) }
                    |> deliverOnMainQueue).start(completed: { [weak self] in self?.installing.remove(key.text) })
            }
        } else if case let .chooseMedia(event, id, seconds, tile) = requestAction.fields {
            let duration = seconds.flatMap(Int32.init(exactly:))
            guard let (file, _, clear) = current.files[id], duration == nil || (input.selected != nil && !clear) else { return call.send(event, [.null]) }
            let token = selection.choose(call, file, current.gifts[file.fileId], duration, tile)
            call.send(event, [.optionalString(token)])
        } else if case let .copyEmoji(id, text, animated) = requestAction.fields, input.selected == nil, let (file, pack, _) = current.files[id] {
            selection.copy(file, pack, text, animated)
        } else if case let .setFocusEmoji(id) = requestAction.fields, let (file, _, clear) = current.files[id] {
            #if DEBUG
            if #available(macOS 13, *), requestAction.operation == .setFocusEmoji, !clear, input.selected != nil {
                _ = updateSomeSettingsInteractively(postbox: engine.account.postbox) { settings in
                    var updated = settings
                    updated.focusIntentStatusActive = file.fileId.id
                    return updated
                }.startStandalone()
            }
            #endif
        }
    }
}
