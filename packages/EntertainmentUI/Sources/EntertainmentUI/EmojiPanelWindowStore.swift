import Foundation
import CoreGraphics
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUtils

struct EmojiPanelWindowRef: Equatable {
    enum Source: Equatable {
        case installed
        case featured
    }
    let id: ItemCollectionId
    let source: Source
    let token: Int
    let want: Int?
    let count: Int
    var prefixable: Bool = false

    var weight: Int {
        return min(self.count, self.want ?? self.count)
    }

    func withWant(_ want: Int?) -> EmojiPanelWindowRef {
        return EmojiPanelWindowRef(id: self.id, source: self.source, token: self.token, want: want, count: self.count, prefixable: self.prefixable)
    }
}

struct EmojiPanelSkeletonPack: Equatable {
    let id: ItemCollectionId
    let info: StickerPackCollectionInfo
    let count: Int
    let source: EmojiPanelWindowRef.Source
    let unread: Bool
    let hasPremium: Bool
    let firstItem: StickerPackItem?
    let token: Int

    static func ==(lhs: EmojiPanelSkeletonPack, rhs: EmojiPanelSkeletonPack) -> Bool {
        return lhs.id == rhs.id && lhs.token == rhs.token && lhs.count == rhs.count && lhs.source == rhs.source && lhs.unread == rhs.unread && lhs.hasPremium == rhs.hasPremium && lhs.info == rhs.info && lhs.firstItem?.file.fileId == rhs.firstItem?.file.fileId
    }

    static func token(hash: Int32, count: Int, firstFileId: Int64?) -> Int {
        var hasher = Hasher()
        hasher.combine(hash)
        hasher.combine(count)
        hasher.combine(firstFileId ?? 0)
        return hasher.finalize()
    }
}

struct EmojiPanelPackSlice: Equatable {
    let items: [StickerPackItem]
    let token: Int
    let limit: Int?
    let count: Int
    let hasPremium: Bool
    let version: Int

    var state: PanelWindowSliceState {
        return PanelWindowSliceState(token: self.token, limit: self.limit)
    }

    static func ==(lhs: EmojiPanelPackSlice, rhs: EmojiPanelPackSlice) -> Bool {
        return lhs.version == rhs.version && lhs.token == rhs.token && lhs.limit == rhs.limit && lhs.count == rhs.count && lhs.hasPremium == rhs.hasPremium
    }
}

final class EmojiPanelFeaturedSearchKeys: Equatable {
    let keys: [ItemCollectionId: Set<String>]

    init(_ keys: [ItemCollectionId: Set<String>]) {
        self.keys = keys
    }

    static func ==(lhs: EmojiPanelFeaturedSearchKeys, rhs: EmojiPanelFeaturedSearchKeys) -> Bool {
        return lhs === rhs
    }
}

struct EmojiPanelWindowedContent: Equatable {
    var installed: [EmojiPanelSkeletonPack] = []
    var featured: [EmojiPanelSkeletonPack] = []
    var featuredSearch: EmojiPanelFeaturedSearchKeys?
    var slices: [ItemCollectionId: EmojiPanelPackSlice] = [:]
    var slicesVersion: Int = 0
    var appliedInitial: Int = 0
    var hasSkeleton: Bool = false

    var installedIds: Set<ItemCollectionId> {
        return Set(self.installed.map(\.id))
    }

    var packSetVersion: Int {
        var hasher = Hasher()
        for pack in self.installed {
            hasher.combine(pack.id)
            hasher.combine(pack.token)
        }
        for pack in self.featured {
            hasher.combine(pack.id)
            hasher.combine(pack.token)
        }
        return hasher.finalize()
    }

    func token(of id: ItemCollectionId) -> Int? {
        if let pack = self.installed.first(where: { $0.id == id }) {
            return pack.token
        }
        return self.featured.first(where: { $0.id == id })?.token
    }

    mutating func dropStaleSlices() {
        var tokens: [ItemCollectionId: Int] = [:]
        for pack in self.featured {
            tokens[pack.id] = pack.token
        }
        for pack in self.installed {
            tokens[pack.id] = pack.token
        }
        let kept = self.slices.filter { tokens[$0.key] == $0.value.token }
        if kept.count != self.slices.count {
            self.slices = kept
            self.slicesVersion += 1
        }
    }

    mutating func merge(_ fetched: [EmojiPanelFetchedSlice], evicted: Set<ItemCollectionId>) {
        guard !fetched.isEmpty || !evicted.isEmpty else {
            return
        }
        var tokens: [ItemCollectionId: Int] = [:]
        for pack in self.featured {
            tokens[pack.id] = pack.token
        }
        for pack in self.installed {
            tokens[pack.id] = pack.token
        }
        var changed = false
        for value in fetched {
            let current = self.slices[value.id].map { (token: $0.token, version: $0.version) }
            guard PanelWindowContent.accepts(incoming: (value.slice.token, value.slice.version), current: current, packToken: tokens[value.id]) else {
                continue
            }
            self.slices[value.id] = value.slice
            changed = true
        }
        for id in evicted where self.slices.removeValue(forKey: id) != nil {
            changed = true
        }
        if changed {
            self.slicesVersion += 1
        }
    }
}

struct EmojiPanelFetchedSlice {
    let id: ItemCollectionId
    let slice: EmojiPanelPackSlice
    let decoded: Int
}

struct EmojiPanelOrderedLists {
    var featuredStatus: [RecentMediaItem] = []
    var recentStatus: [RecentMediaItem] = []
    var recentReactions: [RecentReactionItem] = []
    var topReactions: [RecentReactionItem] = []
    var featuredBackgroundIcon: [RecentMediaItem] = []
    var featuredChannelStatus: [RecentMediaItem] = []
    var defaultTagReactions: [RecentReactionItem] = []
    var uniqueStarGifts: [RecentStarGiftItem] = []

    init() {
    }

    init(_ views: [OrderedItemListView]) {
        for view in views {
            switch view.collectionId {
            case Namespaces.OrderedItemList.CloudFeaturedStatusEmoji:
                self.featuredStatus = view.items.compactMap { $0.contents.get(RecentMediaItem.self) }
            case Namespaces.OrderedItemList.CloudRecentStatusEmoji:
                self.recentStatus = view.items.compactMap { $0.contents.get(RecentMediaItem.self) }
            case Namespaces.OrderedItemList.CloudRecentReactions:
                self.recentReactions = view.items.compactMap { $0.contents.get(RecentReactionItem.self) }
            case Namespaces.OrderedItemList.CloudTopReactions:
                self.topReactions = view.items.compactMap { $0.contents.get(RecentReactionItem.self) }
            case Namespaces.OrderedItemList.CloudFeaturedBackgroundIconEmoji:
                self.featuredBackgroundIcon = view.items.compactMap { $0.contents.get(RecentMediaItem.self) }
            case Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji:
                self.featuredChannelStatus = view.items.compactMap { $0.contents.get(RecentMediaItem.self) }
            case Namespaces.OrderedItemList.CloudDefaultTagReactions:
                self.defaultTagReactions = view.items.compactMap { $0.contents.get(RecentReactionItem.self) }
            case Namespaces.OrderedItemList.CloudUniqueStarGifts:
                self.uniqueStarGifts = view.items.compactMap { $0.contents.get(RecentStarGiftItem.self) }
            default:
                break
            }
        }
    }
}

struct EmojiPanelSkeleton {
    let installed: [EmojiPanelSkeletonPack]
    let lists: [OrderedItemListView]
}

struct EmojiPanelWindowStats {
    var searches: Int = 0
    var lastSearchMs: Double = 0
    var maxSearchMs: Double = 0
    var searchDecodedItems: Int = 0
    var recentFastMs: Double = 0
    var recentFullScans: Int = 0
    var recentFullMs: Double = 0
    var recentMediaLookups: Int = 0
}

final class EmojiPanelRecentResolver {
    private enum Entry {
        case item(StickerPackItem, ItemCollectionId)
        case outside(ItemCollectionId)
        case unknown(Int)
    }

    private let lock = NSLock()
    private var entries: [MediaId: Entry] = [:]

    private func withLock<T>(_ f: () -> T) -> T {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return f()
    }

    private func store(_ id: MediaId, _ entry: Entry) {
        self.withLock {
            self.entries[id] = entry
        }
    }

    func resolve(postbox: Postbox, namespace: ItemCollectionId.Namespace, ids: [MediaId], installed: [ItemCollectionId], lazyDelay: Double) -> Signal<[MediaId: StickerPackItem], NoError> {
        if ids.isEmpty || installed.isEmpty {
            return .single([:])
        }
        let installedSet = Set(installed)
        var hasher = Hasher()
        for id in installed {
            hasher.combine(id)
        }
        let version = hasher.finalize()
        var cached: [MediaId: StickerPackItem] = [:]
        var pending: [MediaId] = []
        self.withLock {
            for id in ids {
                switch self.entries[id] {
                case let .item(item, pack) where installedSet.contains(pack):
                    cached[id] = item
                case let .outside(pack) where !installedSet.contains(pack):
                    break
                case let .unknown(stamp) where stamp == version:
                    break
                default:
                    pending.append(id)
                }
            }
        }
        if pending.isEmpty {
            return .single(cached)
        }
        let fast = postbox.transaction { [weak self] transaction -> ([MediaId: StickerPackItem], [MediaId]) in
            let start = CFAbsoluteTimeGetCurrent()
            var found: [MediaId: StickerPackItem] = [:]
            var unresolved: [MediaId] = []
            for id in pending {
                if let file = transaction.getMedia(id) as? TelegramMediaFile, let reference = file.emojiReference, case let .id(packId, _) = reference {
                    let collectionId = ItemCollectionId(namespace: namespace, id: packId)
                    if installedSet.contains(collectionId) {
                        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: id.id), file: file, indexKeys: [])
                        found[id] = item
                        self?.store(id, .item(item, collectionId))
                    } else {
                        self?.store(id, .outside(collectionId))
                    }
                } else {
                    unresolved.append(id)
                }
            }
            EmojiPanelWindowData.record { stats in
                stats.recentFastMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
                stats.recentMediaLookups += pending.count
            }
            return (found, unresolved)
        }
        return fast |> mapToSignal { [weak self] found, unresolved -> Signal<[MediaId: StickerPackItem], NoError> in
            let merged = cached.merging(found, uniquingKeysWith: { $1 })
            guard !unresolved.isEmpty, let self else {
                return .single(merged)
            }
            let full = postbox.transaction { [weak self] transaction -> [MediaId: StickerPackItem] in
                let start = CFAbsoluteTimeGetCurrent()
                var wanted = Set(unresolved)
                var result = merged
                for collectionId in installed where !wanted.isEmpty {
                    for item in transaction.getItemCollectionItems(collectionId: collectionId) {
                        if let item = item as? StickerPackItem, wanted.remove(item.file.fileId) != nil {
                            result[item.file.fileId] = item
                            self?.store(item.file.fileId, .item(item, collectionId))
                        }
                    }
                }
                for id in wanted {
                    self?.store(id, .unknown(version))
                }
                EmojiPanelWindowData.record { stats in
                    stats.recentFullScans += 1
                    stats.recentFullMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
                }
                return result
            }
            _ = self
            return .single(merged) |> then(.complete() |> delay(lazyDelay, queue: Queue.concurrentDefaultQueue())) |> then(full)
        }
    }
}

enum EmojiPanelWindowData {
    private static let versions = Atomic<Int>(value: 0)
    private static let summaries = Atomic<[ItemCollectionId: (token: Int, count: Int, hasPremium: Bool)]>(value: [:])
    private static let statsValue = Atomic<EmojiPanelWindowStats>(value: EmojiPanelWindowStats())

    static var stats: EmojiPanelWindowStats {
        return self.statsValue.with { $0 }
    }

    static func record(_ f: (inout EmojiPanelWindowStats) -> Void) {
        _ = self.statsValue.modify { current in
            var current = current
            f(&current)
            return current
        }
    }

    static func nextVersion() -> Int {
        return self.versions.modify { $0 + 1 }
    }

    static func namespace(for mode: EmojiesControllerMode) -> ItemCollectionId.Namespace {
        switch mode {
        case .channelStatus:
            return Namespaces.ItemCollection.CloudIconChannelStatusEmoji
        default:
            return Namespaces.ItemCollection.CloudEmojiPacks
        }
    }

    static func orderedLists(for mode: EmojiesControllerMode) -> [Int32] {
        switch mode {
        case .reactions, .quickReaction, .defaultTags:
            return [Namespaces.OrderedItemList.CloudRecentReactions, Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudDefaultTagReactions]
        case .status:
            return [Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentStatusEmoji, Namespaces.OrderedItemList.CloudUniqueStarGifts]
        case .channelStatus:
            return [Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji]
        default:
            return []
        }
    }

    static func supports(_ mode: EmojiesControllerMode) -> Bool {
        switch mode {
        case .emoji, .stories, .status, .reactions, .quickReaction, .defaultTags, .selectAvatar, .forumTopic, .channelReactions, .channelStatus:
            return true
        case .backgroundIcon, .messageEffects:
            return false
        }
    }

    static func hasBuiltinSegments(_ mode: EmojiesControllerMode) -> Bool {
        return mode == .emoji || mode == .stories
    }

    static func skeleton(postbox: Postbox, mode: EmojiesControllerMode) -> Signal<EmojiPanelSkeleton, NoError> {
        let namespace = self.namespace(for: mode)
        let infosKey: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        let listKeys: [PostboxViewKey] = self.orderedLists(for: mode).map { .orderedItemList(id: $0) }
        return postbox.combinedView(keys: [infosKey] + listKeys) |> map { view -> EmojiPanelSkeleton in
            var packs: [EmojiPanelSkeletonPack] = []
            if let infos = view.views[infosKey] as? ItemCollectionInfosView {
                let cached = summaries.with { $0 }
                for entry in infos.entriesByNamespace[namespace] ?? [] {
                    guard let info = entry.info as? StickerPackCollectionInfo else {
                        continue
                    }
                    let first = entry.firstItem as? StickerPackItem
                    let count = Int(entry.count)
                    let token = EmojiPanelSkeletonPack.token(hash: info.hash, count: count, firstFileId: first?.file.fileId.id)
                    var hasPremium = first?.file.isPremiumEmoji ?? false
                    if let summary = cached[entry.id], summary.token == token {
                        hasPremium = summary.hasPremium
                    }
                    packs.append(EmojiPanelSkeletonPack(id: entry.id, info: info, count: count, source: .installed, unread: false, hasPremium: hasPremium, firstItem: first, token: token))
                }
            }
            let lists = listKeys.compactMap { view.views[$0] as? OrderedItemListView }
            return EmojiPanelSkeleton(installed: packs, lists: lists)
        }
    }

    static func featuredSummaries(_ featured: [FeaturedStickerPackItem]) -> (packs: [EmojiPanelSkeletonPack], search: EmojiPanelFeaturedSearchKeys) {
        var keys: [ItemCollectionId: Set<String>] = [:]
        let packs = featured.map { item -> EmojiPanelSkeletonPack in
            let info = item.info._parse()
            let first = item.topItems.first
            let count = item.topItems.count
            var packKeys = Set<String>()
            for packItem in item.topItems {
                for key in packItem.getStringRepresentationsOfIndexKeys() {
                    packKeys.insert(PanelEmojiSearchIndex.normalized(key))
                }
            }
            keys[info.id] = packKeys
            return EmojiPanelSkeletonPack(id: info.id, info: info, count: count, source: .featured, unread: item.unread, hasPremium: item.topItems.contains(where: { $0.file.isPremiumEmoji }), firstItem: first, token: EmojiPanelSkeletonPack.token(hash: info.hash, count: count, firstFileId: first?.file.fileId.id))
        }
        return (packs, EmojiPanelFeaturedSearchKeys(keys))
    }

    static func fetch(postbox: Postbox, refs: [EmojiPanelWindowRef]) -> Signal<[EmojiPanelFetchedSlice], NoError> {
        if refs.isEmpty {
            return .single([])
        }
        return postbox.transaction { transaction -> [EmojiPanelFetchedSlice] in
            var result: [EmojiPanelFetchedSlice] = []
            for ref in refs {
                let items: [StickerPackItem]
                switch ref.source {
                case .installed:
                    items = transaction.getItemCollectionItems(collectionId: ref.id).compactMap { $0 as? StickerPackItem }
                case .featured:
                    items = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks, itemId: FeaturedStickerPackItemId(ref.id.id).rawValue)?.contents.get(FeaturedStickerPackItem.self)?.topItems ?? []
                }
                let hasPremium = items.contains(where: { $0.file.isPremiumEmoji })
                let kept: [StickerPackItem]
                let limit: Int?
                if let want = ref.want, items.count > want {
                    kept = Array(items.prefix(want))
                    limit = want
                } else {
                    kept = items
                    limit = nil
                }
                let slice = EmojiPanelPackSlice(items: kept, token: ref.token, limit: limit, count: items.count, hasPremium: hasPremium, version: nextVersion())
                result.append(EmojiPanelFetchedSlice(id: ref.id, slice: slice, decoded: items.count))
                if ref.source == .installed {
                    let token = ref.token
                    let count = items.count
                    _ = summaries.modify { current in
                        var current = current
                        current[ref.id] = (token: token, count: count, hasPremium: hasPremium)
                        return current
                    }
                }
            }
            return result
        }
    }

    static func fullItems(postbox: Postbox, id: ItemCollectionId, minimum: Int) -> Signal<[StickerPackItem]?, NoError> {
        return postbox.transaction { transaction -> [StickerPackItem]? in
            if let featured = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks, itemId: FeaturedStickerPackItemId(id.id).rawValue)?.contents.get(FeaturedStickerPackItem.self), !featured.topItems.isEmpty, featured.topItems.count >= minimum {
                return featured.topItems
            }
            let installed = transaction.getItemCollectionItems(collectionId: id).compactMap { $0 as? StickerPackItem }
            if !installed.isEmpty, installed.count >= minimum {
                return installed
            }
            return nil
        }
    }

    static func searchInstalled(postbox: Postbox, namespace: ItemCollectionId.Namespace, values: [String], featured: [ItemCollectionId], featuredKeys: EmojiPanelFeaturedSearchKeys?) -> Signal<[StickerPackItem], NoError> {
        return postbox.transaction { transaction -> [StickerPackItem] in
            let start = CFAbsoluteTimeGetCurrent()
            let index = PanelEmojiSearchIndex(values)
            let normalized = index.normalizedValues
            let tokens = PanelEmojiSearchIndex.searchTokens(values).map { ValueBoxKey($0) }
            var seen = Set<MediaId>()
            var result: [StickerPackItem] = []
            var decoded = 0
            for item in transaction.searchItemCollection(namespace: namespace, query: .any(tokens)) {
                decoded += 1
                guard let item = item as? StickerPackItem, item.getStringRepresentationsOfIndexKeys().contains(where: index.contains) else {
                    continue
                }
                if seen.insert(item.file.fileId).inserted {
                    result.append(item)
                }
            }
            let installed = Set(transaction.getItemCollectionsInfos(namespace: namespace).map(\.0))
            for id in featured where !installed.contains(id) {
                if let keys = featuredKeys?.keys[id], keys.isDisjoint(with: normalized) {
                    continue
                }
                guard let entry = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudFeaturedEmojiPacks, itemId: FeaturedStickerPackItemId(id.id).rawValue)?.contents.get(FeaturedStickerPackItem.self) else {
                    continue
                }
                decoded += entry.topItems.count
                for item in entry.topItems where item.getStringRepresentationsOfIndexKeys().contains(where: index.contains) {
                    if seen.insert(item.file.fileId).inserted {
                        result.append(item)
                    }
                }
            }
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
            record { stats in
                stats.searches += 1
                stats.lastSearchMs = elapsed
                stats.maxSearchMs = max(stats.maxSearchMs, elapsed)
                stats.searchDecodedItems += decoded
            }
            return result
        }
    }
}

final class EmojiPanelWindowStore {
    struct Snapshot {
        let version: Int
        let slices: [ItemCollectionId: EmojiPanelPackSlice]
    }

    private final class Waiter {
        let ids: Set<ItemCollectionId>
        let completion: () -> Void
        let timer = MetaDisposable()

        init(ids: Set<ItemCollectionId>, completion: @escaping () -> Void) {
            self.ids = ids
            self.completion = completion
        }
    }

    var planner = PanelWindowPlanner()
    var jumpWait: Double = 0.05
    private let postbox: Postbox
    private let snapshot: () -> Snapshot
    private let apply: ([EmojiPanelFetchedSlice], Set<ItemCollectionId>) -> Void
    private var refs: [EmojiPanelWindowRef] = []
    private var weights: [Int] = []
    private var indexById: [ItemCollectionId: Int] = [:]
    private var refsVersion: Int = 0
    private var layout = PanelSkeletonLayout()
    private var viewport: CGRect?
    private var gate = PanelWindowFetchGate()
    private var inFlight = Set<ItemCollectionId>()
    private var directionState = PanelLayerWindowState()
    private var lastOffset: CGFloat?
    private var lastOffsetTime: Double = 0
    private var speed: CGFloat = 0
    private var lastScrollTime: Double = 0
    private let fetchDisposable = MetaDisposable()
    private let evictTimer = MetaDisposable()
    private var evictScheduled = false
    private var cachedSets: (slicesVersion: Int, refsVersion: Int, loaded: Set<Int>, present: Set<Int>)?
    private var lastPlanned: (minY: CGFloat, slicesVersion: Int, refsVersion: Int, direction: PanelScrollDirection, inFlight: Int)?
    private var pendingTarget: CGRect?
    private var waiters: [Waiter] = []
    var isActive: () -> Bool = { true }

    private(set) var decodedItems: Int = 0
    private(set) var fetchCount: Int = 0
    private(set) var lastFetchMs: Double = 0
    private(set) var plans: Int = 0
    private(set) var skippedPlans: Int = 0

    init(postbox: Postbox, snapshot: @escaping () -> Snapshot, apply: @escaping ([EmojiPanelFetchedSlice], Set<ItemCollectionId>) -> Void) {
        self.postbox = postbox
        self.snapshot = snapshot
        self.apply = apply
    }

    deinit {
        self.fetchDisposable.dispose()
        self.evictTimer.dispose()
        for waiter in self.waiters {
            waiter.timer.dispose()
        }
    }

    func update(refs: [EmojiPanelWindowRef], layout: PanelSkeletonLayout, viewport: CGRect?) {
        if refs != self.refs || layout != self.layout {
            self.refs = refs
            self.weights = refs.map(\.weight)
            var indexById: [ItemCollectionId: Int] = [:]
            for (index, ref) in refs.enumerated() {
                indexById[ref.id] = index
            }
            self.indexById = indexById
            self.layout = layout
            self.refsVersion += 1
        }
        if let viewport {
            self.viewport = viewport
        }
        self.resolveWaiters()
        self.replan(force: true)
    }

    func viewportChanged(_ rect: CGRect) {
        let now = CFAbsoluteTimeGetCurrent()
        if let lastOffset = self.lastOffset, now > self.lastOffsetTime {
            let instant = (rect.minY - lastOffset) / CGFloat(now - self.lastOffsetTime)
            self.speed = self.speed * 0.5 + abs(instant) * 0.5
        }
        if self.lastOffset != rect.minY {
            self.lastScrollTime = now
        }
        self.lastOffset = rect.minY
        self.lastOffsetTime = now
        _ = self.directionState.observe(offset: rect.minY, threshold: rect.height * 0.1)
        self.viewport = rect
        self.replan()
    }

    func isLoaded(rect: CGRect) -> Bool {
        let groups = self.layout.groups(minY: rect.minY, maxY: rect.maxY)
        guard self.layout.count == self.refs.count else {
            return true
        }
        let sets = self.sets()
        return groups.allSatisfy { sets.loaded.contains($0) }
    }

    func prioritize(_ rect: CGRect, completion: (() -> Void)? = nil) {
        let groups = self.layout.count == self.refs.count ? self.layout.groups(minY: rect.minY, maxY: rect.maxY) : 0 ..< 0
        let sets = self.sets()
        let missing = Set(groups.filter { !sets.loaded.contains($0) }.map { self.refs[$0].id })
        if let completion {
            if missing.isEmpty || !self.isActive() {
                completion()
            } else {
                let waiter = Waiter(ids: missing, completion: completion)
                self.waiters.append(waiter)
                waiter.timer.set((Signal<Void, NoError>.complete() |> delay(self.jumpWait, queue: Queue.mainQueue())).start(completed: { [weak self, weak waiter] in
                    guard let self, let waiter else {
                        return
                    }
                    self.finish(waiter)
                }))
            }
        }
        guard !missing.isEmpty else {
            return
        }
        if self.gate.isInFlight {
            self.pendingTarget = rect
        } else {
            self.replan(target: rect)
        }
    }

    func initialFetch(_ refs: [EmojiPanelWindowRef], timeout: Double) -> Signal<[EmojiPanelFetchedSlice], NoError> {
        return Signal { [weak self] subscriber in
            guard let self, !refs.isEmpty, self.gate.begin() else {
                subscriber.putNext([])
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let delivered = Atomic<Bool>(value: false)
            for ref in refs {
                self.inFlight.insert(ref.id)
            }
            let start = CFAbsoluteTimeGetCurrent()
            let timer = (Signal<Void, NoError>.complete() |> delay(timeout, queue: Queue.mainQueue())).start(completed: {
                if !delivered.swap(true) {
                    subscriber.putNext([])
                    subscriber.putCompletion()
                }
            })
            self.fetchDisposable.set((EmojiPanelWindowData.fetch(postbox: self.postbox, refs: refs) |> deliverOnMainQueue).start(next: { [weak self] result in
                timer.dispose()
                let late = delivered.swap(true)
                if !late {
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
                self?.complete(batch: refs, result: result, start: start, applies: late)
            }))
            return ActionDisposable {
                _ = delivered.swap(true)
                timer.dispose()
            }
        } |> runOn(Queue.mainQueue())
    }

    func reset() {
        self.fetchDisposable.set(nil)
        self.evictTimer.set(nil)
        self.evictScheduled = false
        self.gate.reset()
        self.inFlight.removeAll()
        self.refs = []
        self.weights = []
        self.indexById = [:]
        self.refsVersion += 1
        self.layout = PanelSkeletonLayout()
        self.viewport = nil
        self.lastOffset = nil
        self.speed = 0
        self.directionState = PanelLayerWindowState()
        self.cachedSets = nil
        self.lastPlanned = nil
        self.pendingTarget = nil
        let waiters = self.waiters
        self.waiters = []
        for waiter in waiters {
            waiter.timer.dispose()
            waiter.completion()
        }
    }

    var loadedItems: Int {
        return self.snapshot().slices.values.reduce(0) { $0 + $1.items.count }
    }

    var loadedPacks: Int {
        return self.snapshot().slices.count
    }

    private func sets() -> (loaded: Set<Int>, present: Set<Int>) {
        let snapshot = self.snapshot()
        if let cached = self.cachedSets, cached.slicesVersion == snapshot.version, cached.refsVersion == self.refsVersion {
            return (cached.loaded, cached.present)
        }
        var loaded = Set<Int>()
        var present = Set<Int>()
        for (id, slice) in snapshot.slices {
            guard let index = self.indexById[id] else {
                continue
            }
            let ref = self.refs[index]
            present.insert(index)
            if slice.state.satisfies(token: ref.token, want: ref.want) {
                loaded.insert(index)
            }
        }
        self.cachedSets = (snapshot.version, self.refsVersion, loaded, present)
        return (loaded, present)
    }

    private func finish(_ waiter: Waiter) {
        guard let index = self.waiters.firstIndex(where: { $0 === waiter }) else {
            return
        }
        self.waiters.remove(at: index)
        waiter.timer.dispose()
        waiter.completion()
    }

    private func resolveWaiters() {
        guard !self.waiters.isEmpty else {
            return
        }
        let snapshot = self.snapshot()
        for waiter in self.waiters {
            let ready = waiter.ids.allSatisfy { id in
                guard let slice = snapshot.slices[id] else {
                    return false
                }
                guard let index = self.indexById[id] else {
                    return true
                }
                let ref = self.refs[index]
                return slice.state.satisfies(token: ref.token, want: ref.want)
            }
            if ready {
                self.finish(waiter)
            }
        }
    }

    private func complete(batch: [EmojiPanelWindowRef], result: [EmojiPanelFetchedSlice], start: Double, applies: Bool) {
        self.lastFetchMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
        self.fetchCount += 1
        self.decodedItems += result.reduce(0) { $0 + $1.decoded }
        for ref in batch {
            self.inFlight.remove(ref.id)
        }
        _ = self.gate.complete()
        if applies {
            self.apply(result, [])
        }
        self.resolveWaiters()
        if let target = self.pendingTarget {
            self.pendingTarget = nil
            self.replan(target: target)
        }
        self.replan(force: true)
    }

    private func replan(target: CGRect? = nil, force: Bool = false) {
        guard let viewport = target ?? self.viewport, self.layout.count > 0, self.layout.count == self.refs.count, self.isActive() else {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let idle = now - self.lastScrollTime >= 0.5
        let allowEvict = target == nil && idle
        let direction: PanelScrollDirection = target != nil ? .none : self.directionState.direction
        let snapshotVersion = self.snapshot().version
        if target == nil, !force, let last = self.lastPlanned, last.slicesVersion == snapshotVersion, last.refsVersion == self.refsVersion, last.direction == direction, last.inFlight == self.inFlight.count, abs(last.minY - viewport.minY) < viewport.height * 0.1 {
            self.skippedPlans += 1
            return
        }
        if allowEvict {
            self.speed = 0
        }
        self.plans += 1
        let sets = self.sets()
        var inFlight = Set<Int>()
        for id in self.inFlight {
            if let index = self.indexById[id] {
                inFlight.insert(index)
            }
        }
        let plan = self.planner.plan(layout: self.layout, viewport: (viewport.minY, viewport.maxY), direction: direction, speed: target != nil ? 0 : self.speed, weights: self.weights, loaded: sets.loaded, present: sets.present, inFlight: inFlight, allowEvict: allowEvict)
        if target == nil {
            self.lastPlanned = (viewport.minY, snapshotVersion, self.refsVersion, direction, self.inFlight.count)
        }
        if !plan.evict.isEmpty {
            let ids = Set(plan.evict.map { self.refs[$0].id })
            self.apply([], ids)
            self.lastPlanned = nil
        }
        if !allowEvict, target == nil, !self.evictScheduled {
            self.evictScheduled = true
            let wait = max(0.05, 0.5 - (now - self.lastScrollTime))
            self.evictTimer.set((Signal<Void, NoError>.complete() |> delay(wait, queue: Queue.mainQueue())).start(completed: { [weak self] in
                self?.evictScheduled = false
                self?.replan(force: true)
            }))
        }
        guard !plan.fetch.isEmpty else {
            return
        }
        guard self.gate.begin() else {
            if let target {
                self.pendingTarget = target
            }
            return
        }
        let batch = self.planner.batch(plan.fetch, visible: plan.visible, weights: self.weights).map { self.refs[$0] }
        for ref in batch {
            self.inFlight.insert(ref.id)
        }
        self.lastPlanned = nil
        let start = CFAbsoluteTimeGetCurrent()
        self.fetchDisposable.set((EmojiPanelWindowData.fetch(postbox: self.postbox, refs: batch) |> deliverOnMainQueue).start(next: { [weak self] result in
            self?.complete(batch: batch, result: result, start: start, applies: true)
        }))
    }
}
