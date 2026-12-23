import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientStickers {
    struct SamplePack: Equatable {
        let info: StickerPackCollectionInfo
        let topItem: StickerPackItem
        let stored: Int32
        var unread: Bool?
    }

    private static let suggestCustomEmojiKey = "suggestCustomEmoji"

    private static let suggestionModes: [String: EmojiStickerSuggestionMode] = [
        "none": .none,
        "all": .all,
        "installed": .installed,
    ]

    private static func makeSamplePack(id: Int64, namespace: ItemCollectionId.Namespace, title: String, shortName: String, count: Int32, official: Bool, resourceId: Int64, mimeType: String, fileName: String, unread: Bool? = nil) -> SamplePack {
        let info = StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: namespace, id: id),
            flags: official ? [.isOfficial] : [],
            accessHash: id,
            title: title,
            shortName: shortName,
            thumbnail: nil,
            thumbnailFileId: nil,
            immediateThumbnailData: nil,
            hash: Int32(id),
            count: count
        )
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: resourceId),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: resourceId),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: mimeType,
            size: nil,
            attributes: [.FileName(fileName: fileName), .Sticker(displayText: "", packReference: .id(id: id, accessHash: id), maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))],
            alternativeRepresentations: []
        )
        let topItem = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: resourceId), file: file, indexKeys: [])
        return SamplePack(info: info, topItem: topItem, stored: count, unread: unread)
    }

    static let sampleStickerPacks: [SamplePack] = [
        makeSamplePack(id: 701, namespace: Namespaces.ItemCollection.CloudStickerPacks, title: "Animated Ducks", shortName: "animated_ducks", count: 24, official: true, resourceId: ClientSample.emoji + 1, mimeType: "application/x-tgsticker", fileName: "sticker.tgs"),
        makeSamplePack(id: 702, namespace: Namespaces.ItemCollection.CloudStickerPacks, title: "Kite Club", shortName: "kite_club", count: 12, official: false, resourceId: ClientSample.emoji, mimeType: "application/x-tgsticker", fileName: "sticker.tgs"),
    ]

    static let sampleEmojiPacks: [SamplePack] = [
        makeSamplePack(id: 801, namespace: Namespaces.ItemCollection.CloudEmojiPacks, title: "Sample Emoji", shortName: "sample_emoji", count: 16, official: true, resourceId: ClientSample.emoji, mimeType: "application/x-tgsticker", fileName: "sticker.tgs"),
        makeSamplePack(id: 802, namespace: Namespaces.ItemCollection.CloudEmojiPacks, title: "Studio Icons", shortName: "studio_icons", count: 8, official: false, resourceId: ClientSample.emoji + 2, mimeType: "video/webm", fileName: "emoji.webm"),
    ]

    static let sampleFeaturedPacks: [SamplePack] = [
        makeSamplePack(id: 901, namespace: Namespaces.ItemCollection.CloudStickerPacks, title: "Trending Ducks", shortName: "trending_ducks", count: 30, official: true, resourceId: ClientSample.emoji + 1, mimeType: "application/x-tgsticker", fileName: "sticker.tgs", unread: true),
        makeSamplePack(id: 701, namespace: Namespaces.ItemCollection.CloudStickerPacks, title: "Animated Ducks", shortName: "animated_ducks", count: 24, official: true, resourceId: ClientSample.emoji + 1, mimeType: "application/x-tgsticker", fileName: "sticker.tgs", unread: false),
    ]

    static let sampleArchivedPacks: [SamplePack] = [
        makeSamplePack(id: 951, namespace: Namespaces.ItemCollection.CloudStickerPacks, title: "Old Classics", shortName: "old_classics", count: 18, official: false, resourceId: ClientSample.emoji, mimeType: "application/x-tgsticker", fileName: "sticker.tgs"),
    ]

    private let account: Account
    private let engine: TelegramEngine
    private let sample: Bool
    private let preferencesURL: URL

    private let suggestCustomEmoji: ValuePromise<Bool>

    private var sampleStickersList: [SamplePack]
    private var sampleEmojiList: [SamplePack]
    private var sampleArchivedList: [SamplePack]
    private let sampleStickers: ValuePromise<[SamplePack]>
    private let sampleEmoji: ValuePromise<[SamplePack]>
    private let sampleArchived: ValuePromise<[SamplePack]>

    private let archivedInfos = Atomic<[Int64: StickerPackCollectionInfo]>(value: [:])
    private var archivedRevision = 0
    private let archivedRefresh = ValuePromise<Int>(0, ignoreRepeated: false)

    init(account: Account, engine: TelegramEngine, sample: Bool, preferencesURL: URL? = nil) {
        self.account = account
        self.engine = engine
        self.sample = sample
        let url = preferencesURL ?? URL(fileURLWithPath: account.basePath).appendingPathComponent("client-stickers.json")
        self.preferencesURL = url
        self.suggestCustomEmoji = ValuePromise<Bool>(Self.loadSuggestCustomEmoji(from: url), ignoreRepeated: true)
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
            guard let self, case let .bool(on) = value else { return }
            Self.saveSuggestCustomEmoji(on, to: self.preferencesURL)
            self.suggestCustomEmoji.set(on)
        })
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        switch fields {
        case .stickerPreferences:
            let postbox = account.postbox
            return combineLatest(stickerSettings(postbox: postbox), autoplayMediaSettings(postbox: postbox)) |> map { settings, autoplay in
                let mode = Self.suggestionModes.first { $0.value == settings.emojiStickerSuggestionMode }?.key ?? "all"
                return LoomAppDataUpdate(["suggest": .string(mode), "loop": .bool(autoplay.loopAnimatedStickers), "dynamicOrder": .bool(settings.dynamicPackOrder)])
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
                sampleArchivedList.removeAll { String($0.info.id.id) == id }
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

    private func packs(_ kind: String) -> Signal<LoomAppDataUpdate, NoError>? {
        if sample {
            switch kind {
            case "stickers": return sampleStickers.get() |> map { Self.sampleUpdate($0, installed: nil) }
            case "emoji": return sampleEmoji.get() |> map { Self.sampleUpdate($0, installed: nil) }
            default: return .single(LoomAppDataUpdate(.list([])))
            }
        }
        guard let namespace = Self.collectionNamespace(kind) else { return nil }
        return engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCollections.InstalledPackInfos(namespace: namespace)) |> map { entries in
            var files: [TelegramMediaFile] = []
            let items = entries.compactMap { entry -> Value? in
                guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                return LoomStickerPackRecords.pack(info, topItem: entry.firstItem as? StickerPackItem, stored: entry.count, installed: nil, name: ClientMedia.stickerName, files: &files)
            }
            return LoomAppDataUpdate(.list(items), native: files)
        }
    }

    private func featured() -> Signal<LoomAppDataUpdate, NoError> {
        if sample {
            return sampleStickers.get() |> map { installed in
                let ids = Set(installed.map(\.info.id.id))
                return Self.sampleUpdate(Self.sampleFeaturedPacks, installed: ids)
            }
        }
        let installed = engine.loomReadInstalledPacks(namespace: Namespaces.ItemCollection.CloudStickerPacks) |> map { Set($0.map(\.id.id)) }
        return combineLatest(engine.loomReadSyncedFeaturedStickerPacks(), installed) |> map { items, installed in
            var files: [TelegramMediaFile] = []
            let values = items.map { item -> Value in
                let info = item.info._parse()
                var record = LoomStickerPackRecords.pack(info, topItem: item.topItems.first, stored: info.count, installed: installed.contains(info.id.id), name: ClientMedia.stickerName, files: &files)
                if case var .record(fields) = record {
                    fields["unread"] = .bool(item.unread)
                    record = .record(fields)
                }
                return record
            }
            return LoomAppDataUpdate(.list(values), native: files)
        }
    }

    private func archived(_ kind: String) -> Signal<LoomAppDataUpdate, NoError>? {
        if sample {
            return combineLatest(sampleArchived.get(), sampleStickers.get()) |> map { archived, installed in
                let ids = Set(installed.map(\.info.id.id))
                return Self.sampleUpdate(archived, installed: ids)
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
            var files: [TelegramMediaFile] = []
            let items = packs.map { pack in
                LoomStickerPackRecords.pack(pack.info, topItem: pack.topItems.first, stored: pack.info.count, installed: installed.contains(pack.info.id.id), name: ClientMedia.stickerName, files: &files)
            }
            return LoomAppDataUpdate(.list(items), native: files)
        }
    }

    private static func sampleUpdate(_ packs: [SamplePack], installed: Set<Int64>?) -> LoomAppDataUpdate {
        var files: [TelegramMediaFile] = []
        let items = packs.map { pack -> Value in
            var record = LoomStickerPackRecords.pack(pack.info, topItem: pack.topItem, stored: pack.stored, installed: installed.map { $0.contains(pack.info.id.id) }, name: ClientMedia.stickerName, files: &files)
            if let unread = pack.unread, case var .record(fields) = record {
                fields["unread"] = .bool(unread)
                record = .record(fields)
            }
            return record
        }
        return LoomAppDataUpdate(.list(items), native: files)
    }

    private func removeSamplePack(kind: String, id: String, archive: Bool) {
        if kind == "emoji" {
            sampleEmojiList.removeAll { String($0.info.id.id) == id }
            sampleEmoji.set(sampleEmojiList)
            return
        }
        if let index = sampleStickersList.firstIndex(where: { String($0.info.id.id) == id }) {
            let removed = sampleStickersList.remove(at: index)
            sampleStickers.set(sampleStickersList)
            if archive && !sampleArchivedList.contains(where: { $0.info.id.id == removed.info.id.id }) {
                sampleArchivedList.insert(removed, at: 0)
                sampleArchived.set(sampleArchivedList)
            }
        }
    }

    private func reorderSamplePacks(kind: String, ids: [String]) {
        let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        func sort(_ list: [SamplePack]) -> [SamplePack] {
            list.enumerated().sorted { lhs, rhs in
                let left = order[String(lhs.element.info.id.id)] ?? ids.count + lhs.offset
                let right = order[String(rhs.element.info.id.id)] ?? ids.count + rhs.offset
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

    static func loadSuggestCustomEmoji(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = object[suggestCustomEmojiKey] as? Bool else {
            return true
        }
        return value
    }

    static func saveSuggestCustomEmoji(_ value: Bool, to url: URL) {
        var object: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object = existing
        }
        object[suggestCustomEmojiKey] = value
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
