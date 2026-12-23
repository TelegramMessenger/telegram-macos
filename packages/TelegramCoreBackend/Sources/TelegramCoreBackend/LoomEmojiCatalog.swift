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
    private struct Index {
        var files: [String: (File, ItemCollectionId?, Bool)] = [:], records: [String: Value] = [:]
        var packs: [String: (StickerPackCollectionInfo, [StickerPackItem])] = [:]
        var gifts: [MediaId: StarGift.UniqueGift] = [:], search: [(String, Set<String>)] = []

        mutating func add(_ group: String, _ file: File, reaction custom: Bool = false, clear: Bool = false, pack: ItemCollectionId? = nil, keys: [String]? = nil) -> Value {
            let id = "\(group):\(file.fileId.namespace):\(file.fileId.id)"
            let item = File.Accessor(file)
            let value: Value = ["id": .string(id), "fileId": .string(String(file.fileId.id)), "customText": .optionalString(item.customEmojiAlt),
                                "stickerText": .optionalString(item.stickerDisplayText), "custom": .bool(item.stickerDisplayText == nil),
                                "reactionCustom": .bool(custom), "clear": .bool(clear)]
            files[id] = (file, pack, clear)
            records[id] = value
            if let keys { search.append((id, Set(keys))) }
            return value
        }

        mutating func reaction(_ reaction: MessageReaction.Reaction, _ file: File.Accessor?, enabled: Bool = true) -> Value {
            let (kind, id): (String, String) = switch reaction {
            case let .builtin(emoji): ("builtin", emoji)
            case let .custom(fileId): ("custom", String(fileId))
            case .stars: ("stars", "")
            }
            return ["kind": .string(kind), "id": .string(id), "enabled": .bool(enabled), "item": file.map { add("recent", $0._parse(), reaction: kind == "custom") } ?? .null]
        }

        mutating func reactions(_ items: [RecentReactionItem]?) -> Value {
            .list((items ?? []).map { item in
                switch item.content {
                case let .builtin(emoji): return reaction(.builtin(emoji), nil)
                case let .custom(file): return reaction(.custom(file.fileId.id), file)
                case .stars: return reaction(.stars, nil)
                }
            })
        }

        mutating func list(_ group: String, _ files: [File]) -> Value { .list(files.map { add(group, $0) }) }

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
                let values = files.map { add(id, $0.file._parse(), pack: info.id, keys: $0.getStringRepresentationsOfIndexKeys()) }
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
        switch requestRead.fields {
        case let .emojiKeywords(query): return LoomEmojiWindow.keywords(keywords, query, emit)
        case let .emojiFound(query, values, tokens, _):
            guard !query.isEmpty || !values.isEmpty else { emit(.emptyUpdate); return {} }
            let keys = Set(tokens)
            return (index.get() |> deliverOnMainQueue).start(next: { catalog in
                let items = catalog.search.compactMap { keys.isDisjoint(with: $0.1) ? nil : catalog.records[$0.0] }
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
            func files(_ name: String) -> [File] { (lists.media[name] ?? []).map { $0.media._parse() } }
            var gifts: [File] = []
            for item in lists.gifts {
                guard let file = item.starGift.attributes.compactMap({ if case let .model(_, file, _, _) = $0 { return file }; return nil }).first else { continue }
                gifts.append(file)
                if catalog.gifts[file.fileId] == nil { catalog.gifts[file.fileId] = item.starGift }
            }
            let status = input.selected != nil
            let searchable = defaults + ["recentStatus", "featuredStatus", "featuredBackgroundIcon", "featuredChannelStatus"].flatMap(files)
            let available = reactions?.reactions.map { catalog.reaction($0.value, $0.selectAnimation, enabled: $0.isEnabled) }
            let groups = (categories?.groups ?? []).enumerated().map { i, group -> Value in
                ["id": .string(String(i)), "title": .string(group.title), "identifiers": .list(group.identifiers.map(Value.string))]
            }
            var focus = false
            #if DEBUG
            if #available(macOS 13, *) { focus = true }
            #endif
            return (catalog, ["ready": true, "premium": .bool(premium), "selectedId": input.selected.map { .string(String($0)) } ?? .null,
                "focusFilter": .bool(focus), "expirationDate": status ? me?._asPeer().emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null : .null,
                "now": status ? .int(Int(input.now())) : .null, "clear": status ? catalog.add("recent", input.clear(), clear: true) : .null,
                "statusDefaults": catalog.list("recent", defaults), "featuredStatus": catalog.list("recent", files("featuredStatus")),
                "recentStatus": .list(files("recentStatus").map { ["item": catalog.add("recent", $0), "fromDefaultPack": .bool(input.isDefault($0))] }),
                "topReactions": catalog.reactions(lists.reactions["topReactions"]), "recentReactions": catalog.reactions(lists.reactions["recentReactions"]),
                "reactions": available.map(Value.list) ?? .null, "statusSearch": catalog.list("statusSearch", searchable),
                "collectibles": catalog.list("collectibles", gifts), "packs": .list(packs), "categories": .list(groups)])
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
                _ = (engine.stickers.addStickerPackInteractively(info: info, items: preview) |> deliverOnMainQueue).start(completed: { [weak self] in self?.installing.remove(key.text) })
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
