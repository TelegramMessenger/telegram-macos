import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomShareArtwork {
    public typealias Gift = (StarGift.UniqueGift, StarGiftReference?)
    public typealias Assets = (id: PeerId, editable: Bool, premium: () -> Bool,
        render: (LoomShareStyle, [Gift], [TelegramShareThemeBackdrop], [Int64: TelegramMediaFile], [String: StickerPackItem]) -> Void)
    private struct Preferences: Codable {
        let kind: Int32, colorId: Int32?, emojiUnicode: [String], emojiFileIds: [Int64], giftId: Int64?
        let codeRemoveFee: Bool?, codeExpires: Bool?, themeId: String?, backdropId: Int32?
        let gift: StarGift.UniqueGift?, giftReference: StarGiftReference?

        var record: Value {
            let symbols = zip(emojiUnicode, emojiFileIds).prefix(6).compactMap { text, id -> Value? in
                if !text.isEmpty { return LoomShareStyle.Symbol.text(text).value }
                return id == 0 ? nil : LoomShareStyle.Symbol.custom(id).value
            }
            return ["kind": .string(kind == 1 ? "emoji" : kind == 2 && giftId != nil ? "gift" : "color"),
                    "colorId": colorId.map { .int(Int($0)) } ?? .null, "backdropId": backdropId.map { .int(Int($0)) } ?? .null,
                    "emoji": .list(symbols), "giftId": giftId.map { .string(String($0)) } ?? .null,
                    "removeFee": .bool(codeRemoveFee == true), "expires": .bool(codeExpires == true)]
        }
    }

    private let assets: Assets
    private let unicode: Signal<[String: StickerPackItem], NoError>
    private var stickers: [String: StickerPackItem] = [:], custom: [Int64: TelegramMediaFile] = [:]
    private var colors: [TelegramShareThemeBackdrop] = []
    private var inventoryGifts: [Int64: Gift] = [:]
    private var local: Gift?, remote: Gift?
    private var key: String?
    private var current: LoomShareStyle?
    private var synced: Value = .null
    private let saveTask = MetaDisposable()

    public init(_ assets: Assets, _ unicode: Signal<[String: StickerPackItem], NoError>) {
        self.assets = assets
        self.unicode = unicode
    }

    deinit { saveTask.dispose() }

    private final class Preload {
        let work = DisposableSet()
        var gifts: ProfileGiftsContext?
        deinit { work.dispose() }
    }

    private static let preloads = LoomMediaCache<[PeerId], Preload>(capacity: 2)
    private static let backdrops = MetaDisposable()
    private static var backdropOwner: PeerId?

    private static func editable(_ peer: EnginePeer, _ owner: PeerId) -> Bool {
        if peer.id == owner { return true }
        guard case let .channel(channel) = peer, !(channel.addressName ?? "").isEmpty else { return false }
        return channel.flags.contains(.isCreator) || channel.hasPermission(.changeInfo)
    }

    public static func preload(_ engine: TelegramEngine, peer: Peer? = nil) {
        let owner = engine.account.peerId
        let canEdit = peer.map { editable(EnginePeer($0), owner) } ?? true
        guard canEdit || !(peer?.addressName ?? "").isEmpty else { return }
        warm(engine, peer?.id ?? owner, canEdit)
    }

    private static func warm(_ engine: TelegramEngine, _ id: PeerId, _ canEdit: Bool) {
        assert(Thread.isMainThread)
        let owner = engine.account.peerId, key = [owner, id]
        if !preloads.contains(key) {
            let entry = preloads.store(Preload(), for: key)
            entry.work.add((engine.peers.getShareTheme(peerId: id) |> take(1)).start())
            entry.work.add(engine.peers.preloadShareTheme(peerId: id).start())
            if canEdit { entry.gifts = gifts(engine, id) }
            Queue.mainQueue().after(60) { [weak entry] in
                if let entry { preloads.remove(key, if: { $0 === entry }) }
            }
        }
        if backdropOwner != owner {
            backdropOwner = owner
            backdrops.set(engine.peers.shareThemeBackdrops().start())
        }
    }

    public static func target(_ engine: TelegramEngine, _ id: PeerId, _ privacy: Signal<AccountPrivacySettings?, NoError>) -> Signal<(EnginePeer, Bool, Bool)?, NoError> {
        let owner = engine.account.peerId
        warm(engine, id, id == owner)
        return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
        |> mapToSignal { peer -> Signal<(EnginePeer, Bool, Bool)?, NoError> in
            guard let peer else { return .single(nil) }
            let access = editable(peer, owner)
            guard id == owner, (peer.addressName ?? "").isEmpty else { return .single((peer, false, access)) }
            return privacy |> filter { $0 != nil } |> take(1) |> map { (peer, $0?.phoneDiscoveryEnabled == false, access) }
        }
    }

    private static func gifts(_ engine: TelegramEngine, _ id: PeerId) -> ProfileGiftsContext {
        ProfileGiftsContext(account: engine.account, peerId: id, filter: [.unique, .displayed, .hidden])
    }

    func inventory(_ engine: TelegramEngine, _ id: PeerId) -> ProfileGiftsContext? {
        guard id == assets.id, assets.editable else { return nil }
        return Self.preloads.remove([engine.account.peerId, id])?.gifts ?? Self.gifts(engine, id)
    }

    func observeInventory(_ inventory: ProfileGiftsContext, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> Disposable {
        (inventory.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard case .ready = state.dataState else { return }
            let gifts = state.filteredGifts.compactMap { gift -> Gift? in
                guard case let .unique(item) = gift.gift else { return nil }
                return (item, gift.reference)
            }
            self?.inventoryGifts = Dictionary(gifts.map { ($0.0.id, $0) }, uniquingKeysWith: { first, _ in first })
            emit(LoomAppDataUpdate(["ready": true, "gifts": .list(gifts.map { ["id": .string(String($0.0.id)), "slug": .string($0.0.slug)] })]))
        })
    }

    private func gift(_ id: Int64) -> Gift? {
        inventoryGifts[id] ?? (local?.0.id == id ? local : remote?.0.id == id ? remote : nil)
    }

    func stage(_ style: LoomShareStyle) {
        guard key != nil else { return }
        current = style
        assets.render(style, style.gifts.compactMap(gift), colors, custom, stickers)
        if assets.editable {
            saveTask.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in self?.persist() }))
        }
    }

    private func persist() {
        guard let key, let style = current, assets.editable else { return }
        let selected = style.giftId.flatMap(gift)
        let record = Preferences(kind: style.kind == "emoji" ? 1 : style.kind == "gift" ? 2 : 0, colorId: style.colorId,
            emojiUnicode: style.emoji.map { if case let .text(text) = $0 { return text }; return "" },
            emojiFileIds: style.emoji.map { if case let .custom(id) = $0 { return id }; return 0 },
            giftId: style.giftId, codeRemoveFee: style.removeFee, codeExpires: style.expires, themeId: style.themeId,
            backdropId: style.backdropId, gift: selected?.0, giftReference: selected?.1)
        if let data = try? JSONEncoder().encode(record) { UserDefaults.settings.set(data, forKey: key) }
    }

    func save(_ engine: TelegramEngine) {
        guard let style = current, assets.editable else { return }
        saveTask.set(nil)
        persist()
        guard style.ready else { return }
        let update: TelegramShareThemeUpdate
        let target: Value
        if style.kind == "gift" {
            guard let id = style.giftId, style.gifts.contains(id), let (item, ref) = gift(id) else { return }
            update = .gift(gift: item, reference: ref ?? .slug(slug: item.slug))
            target = Self.record(.gift(.unique(item)))
        } else {
            let reactions = style.kind == "emoji" ? style.emoji.compactMap { symbol -> MessageReaction.Reaction? in
                switch symbol {
                case let .text(text): return .builtin(text)
                case let .custom(id): return assets.premium() ? .custom(id) : nil
                }
            } : []
            let backdrop = style.themeId == nil ? style.backdropId : nil
            if reactions.isEmpty && backdrop == nil {
                update = .default
                target = Self.record(.default)
            } else {
                let values = reactions.isEmpty ? nil : reactions
                update = .emojiBackdrop(emojis: values, backdropId: backdrop)
                target = Self.record(.emojiBackdrop(emojis: values, backdropId: backdrop))
            }
        }
        guard synced != target else { return }
        synced = target
        _ = (engine.peers.setShareTheme(peerId: assets.id, theme: update) |> deliverOnMainQueue).start(error: { [weak self] _ in
            if self?.synced == target { self?.synced = .null }
        })
    }

    private static func record(_ theme: TelegramShareTheme?) -> Value {
        switch theme {
        case .none: return .null
        case let .gift(.unique(gift)): return ["kind": "gift", "id": .string(String(gift.id)), "slug": .string(gift.slug)]
        case let .emojiBackdrop(emoji, backdrop):
            let items = (emoji ?? []).compactMap { reaction -> Value? in
                switch reaction {
                case let .builtin(text): return LoomShareStyle.Symbol.text(text).value
                case let .custom(fileId): return LoomShareStyle.Symbol.custom(fileId).value
                case .stars: return nil
                }
            }
            return ["kind": "emoji", "emoji": .list(items), "backdropId": backdrop.map { .int(Int($0)) } ?? .null]
        default: return ["kind": "default"]
        }
    }

    static func observe(_ engine: TelegramEngine, _ id: PeerId, _ host: LoomShareArtwork?, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let renderer = host?.assets.id == id ? host : nil
        let owner = engine.account.peerId
        let key = owner == id ? "qrStudioLook_\(id.toInt64())" : "qrStudioLook_\(owner.toInt64())_\(id.toInt64())"
        let saved = renderer?.assets.editable == true ? UserDefaults.settings.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } : nil
        renderer?.key = key
        if let item = saved?.gift, item.id == saved?.giftId { renderer?.local = (item, saved?.giftReference) }
        let jobs = DisposableSet(), resolve = MetaDisposable()
        jobs.add(resolve)
        var current: Value = .null, colors: Value = .null, received = false, pending = false, revision = 0
        func publish() {
            revision += 1
            emit(LoomAppDataUpdate(["theme": current, "backdrops": colors, "received": .bool(received),
                "local": saved?.record ?? .null, "cachedGift": renderer?.local.map { .string(String($0.0.id)) } ?? .null,
                "unicodeReady": .bool(renderer?.stickers.isEmpty == false), "pending": .bool(pending), "revision": .int(revision)]))
        }
        let localIds = Set((saved?.emojiFileIds ?? []).prefix(6).filter { $0 != 0 })
        func load(_ ids: Set<Int64>) {
            guard let renderer, !ids.isEmpty else { publish(); return }
            pending = true
            publish()
            let files = Array(ids)
            let initial = engine.stickers.resolveInlineStickersLocal(fileIds: files) |> take(1)
            let stream = initial |> mapToSignal { cached -> Signal<([Int64: TelegramMediaFile], Bool), NoError> in
                let missing = files.filter { cached[$0] == nil }
                guard !missing.isEmpty else { return .single((cached, false)) }
                return .single((cached, true)) |> then(engine.stickers.resolveInlineStickers(fileIds: missing) |> take(1) |> map { ($0, false) })
            }
            resolve.set((stream |> deliverOnMainQueue).start(next: { items, loading in
                renderer.custom.merge(items, uniquingKeysWith: { _, new in new })
                pending = loading
                publish()
            }))
        }
        load(localIds)
        if let renderer {
            jobs.add((renderer.unicode |> filter { !$0.isEmpty } |> deliverOnMainQueue).start(next: { items in
                renderer.stickers = items
                publish()
            }))
        }
        jobs.add((engine.peers.getShareTheme(peerId: id) |> deliverOnMainQueue).start(next: { theme in
            received = true
            current = record(theme)
            renderer?.synced = current
            if case let .gift(.unique(item))? = theme { renderer?.remote = (item, nil) }
            if case let .emojiBackdrop(items, _)? = theme {
                load(localIds.union((items ?? []).prefix(6).compactMap { if case let .custom(id) = $0 { return id }; return nil }))
            } else { publish() }
        }))
        jobs.add((engine.peers.shareThemeBackdrops() |> deliverOnMainQueue).start(next: { items in
            renderer?.colors = items
            colors = .list(items.map { item in
                ["id": .int(Int(item.id)), "name": .string(item.name), "center": .int(Int(item.centerColor)),
                 "edge": .int(Int(item.edgeColor)), "pattern": .int(Int(item.patternColor)), "text": .int(Int(item.textColor))]
            })
            publish()
        }))
        return { jobs.dispose(); renderer?.save(engine) }
    }
}
