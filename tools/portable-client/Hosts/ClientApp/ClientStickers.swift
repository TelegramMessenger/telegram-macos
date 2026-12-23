import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientStickers {
    struct Pack: Equatable {
        let id: String
        let title: String
        let shortName: String
        let count: Int
        let stored: Int
        let official: Bool
        var installed: Bool?
        var unread: Bool?

        var value: Value {
            var fields: [String: Value] = [
                "id": .string(id),
                "title": .string(title),
                "shortName": .string(shortName),
                "count": .int(count),
                "stored": .int(stored),
                "thumbnail": "",
                "official": .bool(official),
            ]
            if let installed { fields["installed"] = .bool(installed) }
            if let unread { fields["unread"] = .bool(unread) }
            return .record(LoomRecord(fields))
        }
    }

    static let sampleStickerPacks: [Pack] = [
        Pack(id: "701", title: "Animated Ducks", shortName: "animated_ducks", count: 24, stored: 24, official: true),
        Pack(id: "702", title: "Kite Club", shortName: "kite_club", count: 12, stored: 12, official: false),
    ]

    static let sampleEmojiPacks: [Pack] = [
        Pack(id: "801", title: "Sample Emoji", shortName: "sample_emoji", count: 16, stored: 16, official: true),
        Pack(id: "802", title: "Studio Icons", shortName: "studio_icons", count: 8, stored: 8, official: false),
    ]

    static let sampleFeaturedPacks: [Pack] = [
        Pack(id: "901", title: "Trending Ducks", shortName: "trending_ducks", count: 30, stored: 30, official: true, installed: false, unread: true),
        Pack(id: "701", title: "Animated Ducks", shortName: "animated_ducks", count: 24, stored: 24, official: true, installed: true, unread: false),
    ]

    static let sampleArchivedPacks: [Pack] = [
        Pack(id: "951", title: "Old Classics", shortName: "old_classics", count: 18, stored: 18, official: false, installed: false),
    ]

    private static let suggestionModes: [String: EmojiStickerSuggestionMode] = [
        "none": .none,
        "all": .all,
        "installed": .installed,
    ]

    private let account: Account
    private let engine: TelegramEngine
    private let sample: Bool

    private let suggestCustomEmoji = ValuePromise<Bool>(true, ignoreRepeated: true)

    private var sampleStickersList: [Pack]
    private var sampleEmojiList: [Pack]
    private var sampleArchivedList: [Pack]
    private let sampleStickers: ValuePromise<[Pack]>
    private let sampleEmoji: ValuePromise<[Pack]>
    private let sampleArchived: ValuePromise<[Pack]>

    private let archivedInfos = Atomic<[Int64: StickerPackCollectionInfo]>(value: [:])
    private var archivedRevision = 0
    private let archivedRefresh = ValuePromise<Int>(0, ignoreRepeated: false)

    init(account: Account, engine: TelegramEngine, sample: Bool) {
        self.account = account
        self.engine = engine
        self.sample = sample
        self.sampleStickersList = Self.sampleStickerPacks
        self.sampleEmojiList = Self.sampleEmojiPacks
        self.sampleArchivedList = Self.sampleArchivedPacks
        self.sampleStickers = ValuePromise(Self.sampleStickerPacks, ignoreRepeated: false)
        self.sampleEmoji = ValuePromise(Self.sampleEmojiPacks, ignoreRepeated: false)
        self.sampleArchived = ValuePromise(Self.sampleArchivedPacks, ignoreRepeated: false)
    }

    func setting(_ key: String) -> LoomAppSetting? {
        guard key == "emoji.suggest_custom" else { return nil }
        return LoomAppSetting(key, .bool, observe: { [weak self] emit in
            guard let self else { return {} }
            let disposable = (self.suggestCustomEmoji.get() |> map(Value.bool) |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }, write: { [weak self] value in
            if case let .bool(on) = value { self?.suggestCustomEmoji.set(on) }
        })
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .stickerPreferences:
            let postbox = account.postbox
            return combineLatest(stickerSettings(postbox: postbox), autoplayMediaSettings(postbox: postbox)) |> map { settings, autoplay in
                let mode = Self.suggestionModes.first { $0.value == settings.emojiStickerSuggestionMode }?.key ?? "all"
                return ["suggest": .string(mode), "loop": .bool(autoplay.loopAnimatedStickers), "dynamicOrder": .bool(settings.dynamicPackOrder)]
            }
        case let .stickerPacks(kind):
            return packs(kind)
        case .featuredStickers:
            return featured()
        case let .archivedStickers(kind):
            return archived(kind)
        default:
            return nil
        }
    }

    func perform(_ fields: LoomActionRequest.Fields) -> Bool {
        let postbox = account.postbox
        switch fields {
        case let .setStickerSuggestion(mode):
            guard let value = Self.suggestionModes[mode] else { return true }
            let _ = updateStickerSettingsInteractively(postbox: postbox) { $0.withUpdatedEmojiStickerSuggestionMode(value) }.start()
            return true
        case let .setStickerLoop(enabled):
            let _ = updateAutoplayMediaSettingsInteractively(postbox: postbox) { $0.withUpdatedLoopAnimatedStickers(enabled) }.start()
            return true
        case .togglePackOrder:
            let _ = updateStickerSettingsInteractively(postbox: postbox) { $0.withUpdatedDynamicPackOrder(!$0.dynamicPackOrder) }.start()
            return true
        default:
            return false
        }
    }

    func write(_ fields: LoomWriteRequest.Fields) -> Signal<Void, String>? {
        switch fields {
        case let .removeStickerPack(kind, id, archive):
            if sample {
                removeSamplePack(kind: kind, id: id, archive: archive ?? false)
                return .complete()
            }
            guard let namespace = Self.collectionNamespace(kind), let rawId = Int64(id) else { return .fail("invalid") }
            return engine.stickers.removeStickerPackInteractively(id: ItemCollectionId(namespace: namespace, id: rawId), option: (archive ?? false) ? .archive : .delete)
                |> map { _ in () }
                |> castError(String.self)
        case let .reorderStickerPacks(kind, items):
            let ids = items.compactMap(\.asString)
            if sample {
                reorderSamplePacks(kind: kind, ids: ids)
                return .complete()
            }
            guard let namespace = Self.collectionNamespace(kind) else { return .fail("invalid") }
            return engine.loomReorderStickerPacks(namespace: namespace, ids: ids.compactMap(Int64.init)) |> castError(String.self)
        case let .removeArchivedStickerPack(kind, id):
            if sample {
                sampleArchivedList.removeAll { $0.id == id }
                sampleArchived.set(sampleArchivedList)
                return .complete()
            }
            guard let namespace = Self.archivedNamespace(kind), let rawId = Int64(id) else { return .fail("invalid") }
            let cached: Signal<StickerPackCollectionInfo?, NoError>
            if let info = archivedInfos.with({ $0[rawId] }) {
                cached = .single(info)
            } else {
                cached = engine.stickers.archivedStickerPacks(namespace: namespace) |> take(1) |> map { packs in
                    packs.first(where: { $0.info.id.id == rawId })?.info
                }
            }
            let engine = self.engine
            return cached
                |> castError(String.self)
                |> mapToSignal { info -> Signal<Void, String> in
                    guard let info else { return .fail("invalid") }
                    return engine.stickers.removeArchivedStickerPack(info: info) |> castError(String.self)
                }
                |> deliverOnMainQueue
                |> afterCompleted { [weak self] in
                    guard let self else { return }
                    self.archivedRevision += 1
                    self.archivedRefresh.set(self.archivedRevision)
                }
        default:
            return nil
        }
    }

    private func packs(_ kind: String) -> Signal<Value, NoError>? {
        if sample {
            switch kind {
            case "stickers": return sampleStickers.get() |> map { .list($0.map(\.value)) }
            case "emoji": return sampleEmoji.get() |> map { .list($0.map(\.value)) }
            default: return .single(.list([]))
            }
        }
        guard let namespace = Self.collectionNamespace(kind) else { return nil }
        return engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCollections.InstalledPackInfos(namespace: namespace)) |> map { entries in
            .list(entries.compactMap { entry -> Value? in
                guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                return Self.packRecord(info, stored: entry.count, installed: nil, unread: nil)
            })
        }
    }

    private func featured() -> Signal<Value, NoError> {
        if sample {
            return sampleStickers.get() |> map { installed in
                let ids = Set(installed.map(\.id))
                return .list(Self.sampleFeaturedPacks.map { pack in
                    var item = pack
                    item.installed = ids.contains(pack.id)
                    return item.value
                })
            }
        }
        let installed = engine.loomReadInstalledPacks(namespace: Namespaces.ItemCollection.CloudStickerPacks) |> map { Set($0.map(\.id.id)) }
        return combineLatest(engine.loomReadSyncedFeaturedStickerPacks(), installed) |> map { items, installed in
            .list(items.map { item in
                let info = item.info._parse()
                return Self.packRecord(info, stored: info.count, installed: installed.contains(info.id.id), unread: item.unread)
            })
        }
    }

    private func archived(_ kind: String) -> Signal<Value, NoError>? {
        if sample {
            return combineLatest(sampleArchived.get(), sampleStickers.get()) |> map { archived, installed in
                let ids = Set(installed.map(\.id))
                return .list(archived.map { pack in
                    var item = pack
                    item.installed = ids.contains(pack.id)
                    return item.value
                })
            }
        }
        guard let namespace = Self.archivedNamespace(kind) else { return nil }
        let infos = archivedInfos
        let installed = engine.loomReadInstalledPacks(namespace: Self.collectionNamespace(for: namespace)) |> map { Set($0.map(\.id.id)) }
        let list = archivedRefresh.get() |> mapToSignal { [engine] _ in
            engine.stickers.archivedStickerPacks(namespace: namespace)
        }
        return combineLatest(list, installed) |> map { packs, installed in
            _ = infos.modify { current in
                var next = current
                for pack in packs { next[pack.info.id.id] = pack.info }
                return next
            }
            return .list(packs.map { pack in
                Self.packRecord(pack.info, stored: pack.info.count, installed: installed.contains(pack.info.id.id), unread: nil)
            })
        }
    }

    private func removeSamplePack(kind: String, id: String, archive: Bool) {
        if kind == "emoji" {
            sampleEmojiList.removeAll { $0.id == id }
            sampleEmoji.set(sampleEmojiList)
            return
        }
        if let index = sampleStickersList.firstIndex(where: { $0.id == id }) {
            var removed = sampleStickersList.remove(at: index)
            sampleStickers.set(sampleStickersList)
            if archive && !sampleArchivedList.contains(where: { $0.id == id }) {
                removed.installed = false
                sampleArchivedList.insert(removed, at: 0)
                sampleArchived.set(sampleArchivedList)
            }
        }
    }

    private func reorderSamplePacks(kind: String, ids: [String]) {
        let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        func sort(_ list: [Pack]) -> [Pack] {
            list.enumerated().sorted { lhs, rhs in
                let left = order[lhs.element.id] ?? ids.count + lhs.offset
                let right = order[rhs.element.id] ?? ids.count + rhs.offset
                return left < right
            }.map(\.element)
        }
        if kind == "emoji" {
            sampleEmojiList = sort(sampleEmojiList)
            sampleEmoji.set(sampleEmojiList)
        } else {
            sampleStickersList = sort(sampleStickersList)
            sampleStickers.set(sampleStickersList)
        }
    }

    static func packRecord(_ info: StickerPackCollectionInfo, stored: Int32, installed: Bool?, unread: Bool?) -> Value {
        var fields: [String: Value] = [
            "id": .string(String(info.id.id)),
            "title": .string(info.title),
            "shortName": .string(info.shortName),
            "count": .int(Int(info.count == 0 ? stored : info.count)),
            "stored": .int(Int(stored)),
            "thumbnail": "",
            "official": .bool(info.flags.contains(.isOfficial)),
        ]
        if let installed { fields["installed"] = .bool(installed) }
        if let unread { fields["unread"] = .bool(unread) }
        return .record(LoomRecord(fields))
    }

    private static func collectionNamespace(_ kind: String) -> ItemCollectionId.Namespace? {
        switch kind {
        case "stickers": return Namespaces.ItemCollection.CloudStickerPacks
        case "emoji": return Namespaces.ItemCollection.CloudEmojiPacks
        case "masks": return Namespaces.ItemCollection.CloudMaskPacks
        default: return nil
        }
    }

    private static func archivedNamespace(_ kind: String) -> ArchivedStickerPacksNamespace? {
        switch kind {
        case "stickers": return .stickers
        case "emoji": return .emoji
        case "masks": return .masks
        default: return nil
        }
    }

    private static func collectionNamespace(for archived: ArchivedStickerPacksNamespace) -> ItemCollectionId.Namespace {
        switch archived {
        case .stickers: return Namespaces.ItemCollection.CloudStickerPacks
        case .emoji: return Namespaces.ItemCollection.CloudEmojiPacks
        case .masks: return Namespaces.ItemCollection.CloudMaskPacks
        }
    }
}
