import AppAnalytics
import EmojiCatalog
import Foundation
import FoundationUtils
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class EmojiMedia: LoomBoundLibrary, LoomAppDataHost {
    typealias Selection = (TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?) -> Void

    struct Index {
        var frame = EmojiesFrame(), clear: EngineMedia.Id?
        var packs: [String: (StickerPackCollectionInfo, [StickerPackItem])] = [:], owners: [EngineMedia.Id: EngineItemCollectionId] = [:]
        var search: [(EngineMedia.Id, Set<String>)] = [], searched: [EngineMedia.Id: Int] = [:]

        func file(_ id: String) -> (file: TelegramMediaFile, pack: EngineItemCollectionId?, clear: Bool)? {
            guard let key = EmojiesItem.parseKey(id), let file = frame.items[key]?.attached?.file._parse() else { return nil }
            return (file, owners[key], key == clear)
        }

        mutating func clearRecord(_ file: TelegramMediaFile) -> Value {
            let item = EmojiesItem(file: file)
            clear = item.fileId
            guard case let .record(record) = frame.add(item) else { return .null }
            return .record(record.merging(["clear": true]))
        }

        mutating func fill(
            status: Bool,
            defaults: [TelegramMediaFile],
            lists: PickerEmojiData.Lists,
            reactions: AvailableReactions?,
            clear file: () -> TelegramMediaFile,
            isDefault: (TelegramMediaFile) -> Bool
        ) -> [String: Value] {
            func files(_ name: String) -> [TelegramMediaFile] { (lists.media[name] ?? []).map { $0.media._parse() } }
            let searchable = defaults + ["recentStatus", "featuredStatus", "featuredBackgroundIcon", "featuredChannelStatus"].flatMap(files)
            let available = reactions?.reactions.map { frame.reaction($0.value, $0.selectAnimation, enabled: $0.isEnabled) }
            return [
                "clear": status ? clearRecord(file()) : .null,
                "statusDefaults": frame.files(defaults),
                "featuredStatus": frame.files(files("featuredStatus")),
                "recentStatus": frame.recentStatuses(lists.media["recentStatus"], isDefault: isDefault),
                "topReactions": frame.reactions(lists.reactions["topReactions"] ?? []),
                "recentReactions": frame.reactions(lists.reactions["recentReactions"] ?? []),
                "reactions": available.map(Value.list) ?? .null,
                "statusSearch": frame.files(searchable),
                "collectibles": frame.collectibles(lists.gifts),
            ]
        }

        mutating func sets(_ items: [EngineItemCollectionId: [StickerPackItem]], _ infos: [StickerPackCollectionInfo], _ featured: [FeaturedStickerPackItem]) -> [Value] {
            var result: [Value] = []
            var seen = Set<EngineItemCollectionId>()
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
            for info in infos { append(info, items[info.id] ?? [], installed: true) }
            for pack in featured { append(pack.info._parse(), pack.topItems, installed: false) }
            return result
        }
    }

    private let context: any AccountContextProtocol
    private let selected: Int64?
    private var pending: (String, TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?)?
    private weak var screen: LoomScreenController?
    private let pick: Selection
    private let index = Promise<Index>()
    private var current = Index(), installing = Set<String>()

    public init?(_ arguments: LoomScreenArguments) {
        let peer: TelegramUser? = arguments.native("peer"), reaction: ((TelegramMediaFile) -> Void)? = arguments.native("reactionCallback")
        guard let context = arguments.context, peer != nil || arguments.state["mode"] == "reaction" else { return nil }
        let wear: Selection? = peer.map { peer in { file, starGift, timeout, fromRect in
            context.sayIfRefused(context.reactions.setStatus(file, peer: peer, timestamp: context.timestamp, timeout: timeout, fromRect: fromRect, starGift: starGift))
        } }
        guard let pick: Selection = arguments.native("callback") ?? reaction.map({ react in { file, _, _, _ in react(file) } }) ?? wear else { return nil }
        (self.context, self.selected, self.pick) = (context, peer.map { $0.emojiStatus?.fileId ?? 0 }, pick)
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.analyticsScreen = AnalyticsScreen(rawValue: selected == nil ? "settings.quick_reaction" : "premium.emoji_status")
    }

    public func finish(_ result: Value) {
        guard let choice = pending, result == .string(choice.0) else { return }
        pending = nil
        pick(choice.1, choice.2, choice.3, choice.4)
    }

    public func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case let .emojiKeywords(query):
            return PickerEmojiData.observeKeywords(context, query: query, update: update)
        case let .emojiFound(query, values, tokens, _):
            guard !query.isEmpty || !values.isEmpty else {
                update(.null)
                return {}
            }
            let keys = Set(tokens)
            return (index.get() |> deliverOnMainQueue).start(next: { catalog in
                let items = catalog.search.compactMap { keys.isDisjoint(with: $0.1) ? nil : catalog.frame.items[$0.0]?.record() }
                update(["query": .string(query), "values": .list(values.map(Value.string)), "loading": false, "local": .list(items)])
            }).dispose
        default: break
        }
        let status = selected != nil, context = context, engine = context.engine, selected = selected
        let loading = PanelCatalogLoading().premium(status: status)
        func staged<T>(_ small: Signal<T, NoError>, _ full: Signal<T, NoError>) -> Signal<T, NoError> {
            small |> take(1) |> then(Signal<T, NoError>.complete() |> delay(loading.upgradeDelay, queue: prepareQueue)) |> then(full)
        }
        let lists = context.reactions, collections = status ? lists.statusCollections : lists.emojiCollections
        let small = collections(status ? 2000 : loading.previewLimit ?? 0), full = collections(status ? 8000 : loading.fullLimit)
        let views = staged(small, full)
        let reactions = status ? .single(nil) : context.reactions.stateValue
        let defaults: Signal<[TelegramMediaFile], NoError> = status ? engine.stickers.loadedStickerPack(reference: .iconStatusEmoji, forceActualized: false)
            |> map { result -> [TelegramMediaFile] in
                guard case let .result(_, items, _) = result else { return [] }
                return items.map { $0.file._parse() }
            } |> take(1) : .single([])
        let featured = Signal<[FeaturedStickerPackItem], NoError>.single([])
            |> then((.complete() |> delay(loading.featuredDelay, queue: prepareQueue)) |> then(engine.account.viewTracker.featuredEmojiPacks()))
        let categories = engine.stickers.emojiSearchCategories(kind: status ? .status : .emoji)
        let peer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId))
        let data = combineLatest(queue: prepareQueue, views, defaults, reactions, featured, categories, peer)
        |> map { view, defaults, reactions, featured, categories, me -> (Index, Value) in
            var catalog = Index()
            let premium = me?.isPremium ?? context.isPremium
            var items: [EngineItemCollectionId: [StickerPackItem]] = [:]
            for entry in view.entries { if let item = entry.item as? StickerPackItem { items[entry.index.collectionId, default: []].append(item) } }
            let packs = catalog.sets(items, view.collectionInfos.compactMap { $0.1 as? StickerPackCollectionInfo }, featured)
            let ordered = PickerEmojiData.lists(view.orderedItemListsViews.map { ($0.collectionId, $0.items.map(\.contents)) })
            var value = catalog.fill(
                status: status,
                defaults: defaults,
                lists: ordered,
                reactions: reactions,
                clear: { PanelStatusClear.file(icon: "Icon_Premium_StickerPack", tint: nil) },
                isDefault: { isDefaultStatusesPackId($0.emojiReference) }
            )
            let groups = (categories?.groups ?? []).enumerated().map { i, group -> Value in
                ["id": .string(String(i)), "title": .string(group.title), "identifiers": .list(group.identifiers.map(Value.string))]
            }
            var focus = false
            #if DEBUG
            if #available(macOS 13, *) { focus = true }
            #endif
            value["ready"] = true
            value["premium"] = .bool(premium)
            value["selectedId"] = selected.map { .string(String($0)) } ?? .null
            value["focusFilter"] = .bool(focus)
            value["expirationDate"] = status ? me?.emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null : .null
            value["now"] = status ? .int(Int(context.timestamp)) : .null
            value["packs"] = .list(packs)
            value["categories"] = .list(groups)
            return (catalog, .record(LoomRecord(value)))
        }
        return (data |> deliverOnMainQueue).start(next: { [weak self] index, value in
            self?.current = index
            if let store = self?.screen?.stickerFiles {
                for file in index.frame.items.values.compactMap({ $0.attached?.file._parse() }) { store.register(file) }
            }
            self?.index.set(.single(index))
            update(value)
        }).dispose
    }

    public func perform(_ request: LoomActionRequest, call: LoomCall) {
        if case let .installSets(keys) = request.fields {
            for key in keys {
                guard let (info, preview) = current.packs[key.text], context.isPremium || !preview.contains(where: { $0.file.isPremiumEmoji }),
                      installing.insert(key.text).inserted else { continue }
                _ = (context.engine.stickers.addStickerPackInteractively(info: info, items: preview) |> deliverOnMainQueue).start(completed: { [weak self] in
                    self?.installing.remove(key.text)
                })
            }
        } else if case let .chooseMedia(event, id, seconds, tile) = request.fields {
            let duration = seconds.flatMap(Int32.init(exactly:))
            guard let (file, _, clear) = current.file(id), duration == nil || (selected != nil && !clear) else { return call.send(event, [.null]) }
            let token = choose(call, file, current.frame.gifts[file.fileId], duration, tile)
            call.send(event, [token.map(Value.string) ?? .null])
        } else if case let .copyEmoji(id, text, animated) = request.fields, selected == nil, let (file, pack, _) = current.file(id) {
            Self.copy(file, pack, text, animated)
        } else if case let .setFocusEmoji(id) = request.fields, let (file, _, clear) = current.file(id), !clear, selected != nil {
            PickerEmojiData.setFocusIntentStatus(file.fileId.id, engine: context.engine)
        }
    }

    private func choose(_ call: LoomCall, _ file: TelegramMediaFile, _ gift: StarGift.UniqueGift?, _ timeout: Int32?, _ tile: String) -> String? {
        guard pending == nil else { return nil }
        var rect: CGRect?
        if selected != nil, let view = call.origin as? LoomView, let window = view.window, let element = view.element(id: tile + ".media") {
            rect = context.window.convertFromScreen(window.convertToScreen(view.convert(view.rect(of: element), to: nil)))
        }
        let token = UUID().uuidString
        pending = (token, file, gift, timeout, rect)
        return token
    }

    private static func copy(_ file: TelegramMediaFile, _ pack: EngineItemCollectionId?, _ text: String, _ animated: Bool) {
        let range = 0..<text.length
        let attributes: [ChatTextInputAttribute] = animated ? [.animated(range, text, file.fileId.id, file, pack)] : []
        copyToClipboard(ChatTextInputState(inputText: text, selectionRange: range, attributes: attributes))
    }
}
