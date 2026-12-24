import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientTopicPicker: LoomAppDataBackend {
    static let document = "entertainment.emojies"
    private static let letter = "-1_0"
    private static let blank: [String: Value] = [
        "ready": true, "mode": "forumTopic", "ignorePremium": false, "isSelfChat": false, "isGlass": false, "showsGlassSurface": false, "dark": false, "customTint": .null, "bottomInset": 0,
        "canDrag": false, "canSendLarge": false, "debugFocusFilter": false, "previewBudget": 0, "categories": [], "messageEffects": [], "segments": [], "recentEmoji": [], "skins": [], "recentAnimated": [],
        "topReactions": [], "recentReactions": [], "reactions": .null, "statusDefaults": [], "recentStatus": [], "featuredStatus": [], "statusSearch": [], "gifts": [], "expirationDate": .null, "timestamp": 0,
    ]

    let hub = LoomAppDataHub()
    var picked: (ClientTopicMark, StickerPackItem?) -> Void = { _, _ in }
    private let account: Account
    private let engine: TelegramEngine
    private let media: ClientMedia
    private let icons: Signal<[StickerPackItem], NoError>
    private let records = EmojiesPackRecords()
    private let mark: ValuePromise<ClientTopicMark>
    private let adding = DisposableSet()
    private var letter: ClientTopicMark
    private var packs: [String: EmojiesPack] = [:]
    private var items: [String: StickerPackItem] = [:]
    private var candidates: [(StickerPackItem, Set<String>)] = []
    private var results: EmojiSearchContext?

    init(_ account: Account, engine: TelegramEngine, media: ClientMedia, icons: Signal<[StickerPackItem], NoError>, letter: ClientTopicMark, mark: ClientTopicMark) {
        (self.account, self.engine, self.media, self.icons, self.letter) = (account, engine, media, icons, letter)
        self.mark = ValuePromise(mark, ignoreRepeated: true)
    }

    deinit { adding.dispose() }

    func show(_ mark: ClientTopicMark) { self.mark.set(mark) }

    func install(_ libraries: LoomLibraries) {
        libraries.implementSource("emojiPanel.mediaSelection") { [mark] _, _, emit in
            let watching = (mark.get() |> deliverOnMainQueue).start(next: { mark in
                guard case let .emoji(id) = mark else { return emit([]) }
                emit([["key": .string(String(id)), "kind": "custom", "order": .null, "type": "normal"]])
            })
            return { watching.dispose() }
        }
        libraries.implementAction("emojiPanel.insertCustomEmoji") { [weak self] arguments, _ in self?.pick(arguments.first?.asString ?? "") }
    }

    private func pick(_ key: String) {
        if key == Self.letter { picked(letter, nil) } else if let item = items[key] { picked(.emoji(item.file.fileId.id), item) }
    }

    func setting(_ key: String) -> LoomAppSetting? { nil }

    func present(_ native: Any, for call: LoomCall) {}

    func write(_ request: LoomWriteRequest, _ call: LoomCall) { call.fail(.string("unsupported")) }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case .moreEmoji: results?.loadMore()
        case let .installSets(ids): ids.compactMap { packs[$0.text] }.forEach(add)
        default: Log.note("no action: \(request.operation.rawValue)")
        }
    }

    private func add(_ pack: EmojiesPack) {
        let engine = engine, reference = StickerPackReference.id(id: pack.info.id.id, accessHash: pack.info.accessHash)
        adding.add((engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> mapToSignal { loaded -> Signal<Void, NoError> in
            guard case let .result(info, items, _) = loaded else { return .complete() }
            return engine.stickers.addStickerPackInteractively(info: info._parse(), items: items) |> map { _ in }
        } |> take(1)).start())
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let values = read(request.fields) else { return {} }
        let reading = (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) })
        return { reading.dispose() }
    }

    private func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .emojiWindow: return window
        case let .emojiKeywords(query): return query.isEmpty ? .single(.null) : keywords(query)
        case let .emojiFound(query, values, tokens, remote): return query.isEmpty && values.isEmpty ? .single(.null) : found(query, values, tokens, remote)
        default: return nil
        }
    }

    private var installed: Signal<[EmojiesPack], NoError> {
        let space = Namespaces.ItemCollection.CloudEmojiPacks, key = PostboxViewKey.itemCollectionInfos(namespaces: [space]), postbox = account.postbox
        return postbox.combinedView(keys: [key]) |> mapToSignal { views in
            let entries = (views.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[space] ?? []
            return postbox.transaction { transaction in
                entries.compactMap { entry in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    let items = transaction.getItemCollectionItems(collectionId: info.id).compactMap { $0 as? StickerPackItem }
                    return EmojiesPack(kind: .installed, info: info, items: items.map { EmojiesItem($0) }, first: entry.firstItem as? StickerPackItem)
                }
            }
        }
    }

    private var featured: Signal<[EmojiesPack], NoError> {
        .single([]) |> then(account.viewTracker.featuredEmojiPacks() |> map { packs in
            packs.map { EmojiesPack(kind: .featured, info: $0.info._parse(), items: $0.topItems.map { EmojiesItem($0) }, first: $0.topItems.first) }
        })
    }

    private var window: Signal<Value, NoError> {
        let premium = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> map { $0?.isPremium == true } |> distinctUntilChanged
        let packs = combineLatest(queue: .mainQueue(), installed, featured, .single([]) |> then(icons)) |> map { [weak self] in self?.fields($0 + $1, $2) ?? [:] }
        return combineLatest(queue: .mainQueue(), packs, premium, mark.get()) |> map { [weak self] fields, isPremium, mark in
            if case .letter = mark { self?.letter = mark }
            let icon: Value = (self?.letter).map { EmojiesItem.letter(Self.letter, ClientTopicMark.icon + $0.spec) } ?? .null
            return .record(LoomRecord(fields.merging(["isPremium": .bool(isPremium), "userIsPremium": .bool(isPremium), "topicIcon": icon]) { $1 }))
        }
    }

    private func fields(_ packs: [EmojiesPack], _ icons: [StickerPackItem]) -> [String: Value] {
        let (values, candidates) = records.update(packs)
        self.candidates = candidates
        packs.forEach(learn)
        return Self.blank.merging(["packs": .list(values), "topics": .list(icons.map(record))]) { $1 }
    }

    private func learn(_ pack: EmojiesPack) {
        if packs[pack.key]?.items.isEmpty ?? true { packs[pack.key] = pack }
        for item in pack.items { items[item.key] = item.attached }
    }

    private func record(_ item: StickerPackItem) -> Value {
        let known = EmojiesItem(item)
        items[known.key] = item
        return known.record()
    }

    private func keywords(_ query: String) -> Signal<Value, NoError> {
        engine.stickers.searchEmojiKeywords(inputLanguageCode: SystemLanguage.current.code, query: query.lowercased(), completeMatch: false) |> map { words in
            var seen = Set<String>()
            let values = words.flatMap(\.emoticons).filter { seen.insert($0).inserted }
            return ["query": .string(query), "values": .list(values.map { .string($0) })]
        } |> distinctUntilChanged |> delay(0.15, queue: .mainQueue())
    }

    private func found(_ query: String, _ values: [String], _ tokens: [String], _ remote: Bool) -> Signal<Value, NoError> {
        let postbox = account.postbox, stickers = engine.stickers
        let local: Signal<[StickerPackItem], NoError> = tokens.isEmpty ? .single([]) : postbox.transaction { transaction in
            transaction.searchItemCollection(namespace: Namespaces.ItemCollection.CloudEmojiPacks, query: .any(tokens.map { ValueBoxKey($0) })).compactMap { $0 as? StickerPackItem }
        }
        results = remote ? stickers.emojiSearchContext(query: query.isEmpty ? nil : query, emoticon: values, inputLanguageCode: query.isEmpty ? "" : SystemLanguage.current.code) : nil
        let page = results.map { $0.state |> map(Optional.some) } ?? .single(nil)
        let sets: Signal<(FoundStickerSets, Bool), NoError> = !remote || query.isEmpty ? .single((FoundStickerSets(), false)) : stickers.searchEmojiSets(query: query) |> mapToSignal { known in
            .single((known, true)) |> then((.single(FoundStickerSets()) |> then(stickers.searchEmojiSetsRemotely(query: query))) |> map { (known.merge(with: $0), false) })
        }
        return combineLatest(queue: .mainQueue(), local, page, sets) |> map { [weak self] local, page, sets in
            guard let self else { return .null }
            let attached = candidates.compactMap { Set(tokens).isDisjoint(with: $0.1) ? nil : $0.0 }
            var fields = matches(sets.0)
            fields["items"] = .list((page?.items ?? []).map { self.record(StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: $0.fileId.id), file: $0, indexKeys: [])) })
            fields["local"] = .list((attached + local).map(record))
            fields["query"] = .string(query)
            fields["values"] = .list(values.map { .string($0) })
            fields["loading"] = .bool(page?.isLoadingMore == true || sets.1)
            fields["more"] = .bool(page != nil)
            return .record(LoomRecord(fields))
        }
    }

    private func matches(_ sets: FoundStickerSets) -> [String: Value] {
        let infos = sets.infos.compactMap { _, info, _, installed in (info as? StickerPackCollectionInfo).map { ($0, installed) } }
        let entries = sets.entries.compactMap { entry in (entry.item as? StickerPackItem).map { (entry.index.collectionId, $0) } }, grouped = Dictionary(grouping: entries, by: \.0)
        for (info, _) in infos { learn(EmojiesPack(kind: .featured, info: info, items: (grouped[info.id] ?? []).map { EmojiesItem($0.1) }, first: nil)) }
        return ["infos": .list(infos.map { ["id": .string(String($0.0.id.id)), "title": .string($0.0.title), "installed": .bool($0.1)] }),
                "entries": .list(entries.map { ["pack": .string(String($0.0.id)), "item": record($0.1)] })]
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        let parts = name.split(separator: ":").map(String.init)
        if parts.count == 3, parts[0] == "emojiesFile" { return items[parts[1]].map { draw($0.file._parse(), canvas, rect, on: screen) } ?? true }
        guard parts.count == 4, parts[0] == "emojiesTab" else { return false }
        if parts[1] == "fid" { return media.custom(parts[2], canvas, rect, on: screen) }
        guard let pack = packs[parts[2]] else { return true }
        if parts[1] == "thumb", let picture = pack.picture { return draw(picture, of: .id(id: pack.info.id.id, accessHash: pack.info.accessHash), canvas, rect, on: screen) }
        return (pack.first ?? pack.items.first?.attached).map { draw($0.file._parse(), canvas, rect, on: screen) } ?? true
    }

    private func draw(_ file: TelegramMediaFile, of pack: StickerPackReference? = nil, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        media.know(file, thumbnailOf: pack)
        return media.draw(ClientMedia.emoji + String(file.fileId.id), canvas, rect, on: screen)
    }
}

private extension EmojiesItem {
    static func letter(_ key: String, _ media: String) -> Value {
        ["id": .string(key), "customText": .null, "stickerText": .null, "giftColors": .null, "isAnimatedSticker": false, "isBundle": false, "isCustomEmoji": false, "isPremium": false, "isTemplate": false, "media": .string(media)]
    }
}

private extension EmojiesPack {
    var picture: TelegramMediaFile? {
        info.thumbnail.map { still in
            TelegramMediaFile(fileId: MediaId(namespace: 0, id: info.id.id), partialReference: nil, resource: still.resource, previewRepresentations: [still], videoThumbnails: [], immediateThumbnailData: info.immediateThumbnailData,
                              mimeType: still.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil,
                              attributes: [.FileName(fileName: still.typeHint == .video ? "webm-preview" : "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)],
                              alternativeRepresentations: [])
        }
    }
}
