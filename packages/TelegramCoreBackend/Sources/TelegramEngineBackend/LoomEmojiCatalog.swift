import EmojiCatalog
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomEmojiCatalog {
    typealias File = TelegramMediaFile
    public typealias Inputs = (selected: Int64?, premium: () -> Bool, now: () -> Int32, queue: Queue,
        views: Signal<ItemCollectionsView, NoError>, reactions: Signal<AvailableReactions?, NoError>, featuredDelay: Double,
        categories: EmojiSearchCategories.Kind, clear: () -> TelegramMediaFile, isDefault: (TelegramMediaFile) -> Bool)
    public typealias Selection = (bind: ([TelegramMediaFile]) -> Void, choose: (LoomCall, TelegramMediaFile, StarGift.UniqueGift?, Int32?, String) -> String?,
        copy: (TelegramMediaFile, ItemCollectionId?, String, Bool) -> Void)
    struct Index {
        var frame = EmojiesFrame(), clear: MediaId?
        var packs: [String: (StickerPackCollectionInfo, [StickerPackItem])] = [:], owners: [MediaId: ItemCollectionId] = [:]
        var search: [(MediaId, Set<String>)] = [], searched: [MediaId: Int] = [:]

        func file(_ id: String) -> (file: File, pack: ItemCollectionId?, clear: Bool)? {
            guard let key = EmojiesItem.parseKey(id), let file = frame.items[key]?.attached?.file._parse() else { return nil }
            return (file, owners[key], key == clear)
        }

        mutating func clearRecord(_ file: File) -> Value {
            let item = EmojiesItem(file: file)
            clear = item.fileId
            guard case let .record(record) = frame.add(item) else { return .null }
            return .record(record.merging(["clear": true]))
        }

        mutating func fill(status: Bool, defaults: [File], lists: LoomEmojiWindow.Lists, reactions: AvailableReactions?, clear file: () -> File,
                           isDefault: (File) -> Bool) -> [String: Value] {
            func files(_ name: String) -> [File] { (lists.media[name] ?? []).map { $0.media._parse() } }
            let searchable = defaults + ["recentStatus", "featuredStatus", "featuredBackgroundIcon", "featuredChannelStatus"].flatMap(files)
            let available = reactions?.reactions.map { frame.reaction($0.value, $0.selectAnimation, enabled: $0.isEnabled) }
            return ["clear": status ? clearRecord(file()) : .null, "statusDefaults": frame.files(defaults), "featuredStatus": frame.files(files("featuredStatus")),
                    "recentStatus": frame.recentStatuses(lists.media["recentStatus"], isDefault: isDefault),
                    "topReactions": frame.reactions(lists.reactions["topReactions"] ?? []), "recentReactions": frame.reactions(lists.reactions["recentReactions"] ?? []),
                    "reactions": available.map(Value.list) ?? .null, "statusSearch": frame.files(searchable), "collectibles": frame.collectibles(lists.gifts)]
        }

        mutating func sets(_ view: ItemCollectionsView, _ featured: [FeaturedStickerPackItem]) -> [Value] {
            var items: [ItemCollectionId: [StickerPackItem]] = [:], result: [Value] = []
            for entry in view.entries {
                if let item = entry.item as? StickerPackItem { items[entry.index.collectionId, default: []].append(item) }
            }
            var seen = Set<ItemCollectionId>()
            func append(_ info: StickerPackCollectionInfo, _ files: [StickerPackItem], installed: Bool) {
                guard !files.isEmpty, seen.insert(info.id).inserted else { return }
                let key = String(info.id.id)
                if !installed { packs[key] = (info, files) }
                let values = files.map { item -> Value in
                    let entry = EmojiesItem(item)
                    if owners[entry.fileId] == nil { owners[entry.fileId] = info.id }
                    let keys = Set(item.getStringRepresentationsOfIndexKeys())
                    if let at = searched[entry.fileId] { search[at].1.formUnion(keys) } else { searched[entry.fileId] = search.count; search.append((entry.fileId, keys)) }
                    return frame.add(entry)
                }
                result.append(["id": .string("pack." + key), "title": .string(info.title), "installed": .bool(installed),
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
        switch requestRead.fields {
        case let .emojiKeywords(query): return LoomEmojiWindow.keywords(keywords, query, emit)
        case let .emojiFound(query, values, tokens, _):
            guard !query.isEmpty || !values.isEmpty else { emit(.emptyUpdate); return {} }
            let keys = Set(tokens)
            return (index.get() |> deliverOnMainQueue).start(next: { catalog in
                let items = catalog.search.compactMap { keys.isDisjoint(with: $0.1) ? nil : catalog.frame.items[$0.0]?.record() }
                emit(LoomAppDataUpdate(["query": .string(query), "values": .list(values.map(Value.string)), "loading": false, "local": .list(items)]))
            }).dispose
        default: break
        }
        let defaults: Signal<[File], NoError> = input.selected == nil ? .single([]) : engine.stickers.loadedStickerPack(reference: .iconStatusEmoji, forceActualized: false)
            |> map { result -> [File] in
                guard case let .result(_, items, _) = result else { return [] }
                return items.map { $0.file._parse() }
            } |> take(1)
        let featured = Signal<[FeaturedStickerPackItem], NoError>.single([]) |> then((.complete() |> delay(input.featuredDelay, queue: input.queue)) |> then(engine.account.viewTracker.featuredEmojiPacks()))
        let categories = engine.stickers.emojiSearchCategories(kind: input.categories)
        let peer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId))
        let data = combineLatest(queue: input.queue, input.views, defaults, input.reactions, featured, categories, peer)
        |> map { view, defaults, reactions, featured, categories, me -> (Index, Value) in
            var catalog = Index()
            let premium = me?.isPremium ?? input.premium()
            let packs = catalog.sets(view, featured)
            let lists = LoomEmojiWindow.lists(view.orderedItemListsViews)
            let status = input.selected != nil
            var value = catalog.fill(status: status, defaults: defaults, lists: lists, reactions: reactions, clear: input.clear, isDefault: input.isDefault)
            let groups = (categories?.groups ?? []).enumerated().map { i, group -> Value in
                ["id": .string(String(i)), "title": .string(group.title), "identifiers": .list(group.identifiers.map(Value.string))]
            }
            var focus = false
            #if DEBUG
            if #available(macOS 13, *) { focus = true }
            #endif
            value["ready"] = true
            value["premium"] = .bool(premium)
            value["selectedId"] = input.selected.map { .string(String($0)) } ?? .null
            value["focusFilter"] = .bool(focus)
            value["expirationDate"] = status ? me?._asPeer().emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null : .null
            value["now"] = status ? .int(Int(input.now())) : .null
            value["packs"] = .list(packs)
            value["categories"] = .list(groups)
            return (catalog, .record(LoomRecord(value)))
        }
        return (data |> deliverOnMainQueue).start(next: { [weak self] index, value in
            self?.current = index
            selection.bind(index.frame.items.values.compactMap { $0.attached?.file._parse() })
            self?.index.set(.single(index))
            emit(LoomAppDataUpdate(value))
        }).dispose
    }

    func perform(_ engine: TelegramEngine, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        if case let .installSets(keys) = requestAction.fields {
            for key in keys {
                guard let (info, preview) = current.packs[key.text], input.premium() || !preview.contains(where: { $0.file.isPremiumEmoji }),
                      installing.insert(key.text).inserted else { continue }
                _ = (engine.stickers.addStickerPackInteractively(info: info, items: preview) |> deliverOnMainQueue).start(completed: { [weak self] in self?.installing.remove(key.text) })
            }
        } else if case let .chooseMedia(event, id, seconds, tile) = requestAction.fields {
            let duration = seconds.flatMap(Int32.init(exactly:))
            guard let (file, _, clear) = current.file(id), duration == nil || (input.selected != nil && !clear) else { return call.send(event, [.null]) }
            let token = selection.choose(call, file, current.frame.gifts[file.fileId], duration, tile)
            call.send(event, [.optionalString(token)])
        } else if case let .copyEmoji(id, text, animated) = requestAction.fields, input.selected == nil, let (file, pack, _) = current.file(id) {
            selection.copy(file, pack, text, animated)
        } else if case let .setFocusEmoji(id) = requestAction.fields, let (file, _, clear) = current.file(id) {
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
