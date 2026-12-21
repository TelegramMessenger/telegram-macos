import Foundation
import FoundationUtils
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

    var weight: Int {
        return min(self.count, self.want ?? self.count)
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

    private var packTokens: [ItemCollectionId: Int] {
        var tokens: [ItemCollectionId: Int] = [:]
        for pack in self.featured {
            tokens[pack.id] = pack.token
        }
        for pack in self.installed {
            tokens[pack.id] = pack.token
        }
        return tokens
    }

    mutating func dropStaleSlices() {
        let tokens = packTokens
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
        let tokens = packTokens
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
}

struct EmojiPanelSkeleton {
    let installed: [EmojiPanelSkeletonPack]
    let lists: EmojiesLoomSession.Lists
}

enum EmojiPanelWindowData {
    private static let versions = Atomic<Int>(value: 0)
    fileprivate static let summaries = Atomic<[ItemCollectionId: (token: Int, count: Int, hasPremium: Bool)]>(value: [:])

    static func nextVersion() -> Int {
        return self.versions.modify { $0 + 1 }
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
                    packKeys.insert(key)
                }
            }
            keys[info.id] = packKeys
            return EmojiPanelSkeletonPack(id: info.id, info: info, count: count, source: .featured, unread: item.unread, hasPremium: item.topItems.contains(where: { $0.file.isPremiumEmoji }), firstItem: first, token: EmojiPanelSkeletonPack.token(hash: info.hash, count: count, firstFileId: first?.file.fileId.id))
        }
        return (packs, EmojiPanelFeaturedSearchKeys(keys))
    }

    static func fetch(_ source: EmojiesLoomSession.Collections, refs: [EmojiPanelWindowRef]) -> Signal<[EmojiPanelFetchedSlice], NoError> {
        source.page(refs.map { ($0.id, $0.source == .featured, $0.want) }) |> map { page in
            zip(refs, page).map { ref, entry in
                if ref.source == .installed {
                    _ = summaries.modify { current in
                        var updated = current
                        updated[ref.id] = (ref.token, entry.count, entry.premium)
                        return updated
                    }
                }
                let slice = EmojiPanelPackSlice(items: entry.items, token: ref.token, limit: entry.items.count < entry.count ? ref.want : nil,
                    count: entry.count, hasPremium: entry.premium, version: nextVersion())
                return EmojiPanelFetchedSlice(id: ref.id, slice: slice)
            }
        }
    }

    static func skeleton(_ source: EmojiesLoomSession.Collections, _ names: [String]) -> Signal<EmojiPanelSkeleton, NoError> {
        source.observe(names, nil, false) |> map { entries, lists in
            let cached = summaries.with { $0 }
            let packs = entries.map { info, first, count, _ -> EmojiPanelSkeletonPack in
                let token = EmojiPanelSkeletonPack.token(hash: info.hash, count: count, firstFileId: first?.file.fileId.id)
                let summary = cached[info.id]
                let premium = summary?.token == token ? summary?.hasPremium : first?.file.isPremiumEmoji
                return EmojiPanelSkeletonPack(id: info.id, info: info, count: count, source: .installed, unread: false, hasPremium: premium ?? false, firstItem: first, token: token)
            }
            return EmojiPanelSkeleton(installed: packs, lists: lists)
        }
    }

    static func search(_ source: EmojiesLoomSession.Collections, values: [String], featured: [ItemCollectionId], featuredKeys: EmojiPanelFeaturedSearchKeys?) -> Signal<[StickerPackItem], NoError> {
        guard let planner = PanelEmojiSearch(values) else { return .single([]) }
        let prepared = planner.installedSearch(values, featuredKeys: featured.map { id in featuredKeys?.keys[id].map(Array.init) })
        return source.search(prepared.tokens, prepared.featured.map { featured[$0] })
        |> deliverOn(prepareQueue)
        |> map { candidates in
            let matches = planner.matchingIndices(in: candidates) { (.index($0.getStringRepresentationsOfIndexKeys()), false) }.map { candidates[$0] }
            let ids = matches.map { "\($0.file.fileId.namespace):\($0.file.fileId.id)" }
            return planner.uniqueIndices(ids).map { matches[$0] }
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

    private let planner = PanelViewportPlanner()
    var jumpWait: Double = 0.05
    private let source: EmojiesLoomSession.Collections
    private let snapshot: () -> Snapshot
    private let apply: ([EmojiPanelFetchedSlice], Set<ItemCollectionId>) -> Void
    private var refs: [EmojiPanelWindowRef] = []
    private var indexById: [ItemCollectionId: Int] = [:]
    private var refsVersion: Int = 0
    private var layout = PanelSkeletonLayout()
    private var viewport: CGRect?
    private var gate = PanelWindowFetchGate()
    private var inFlight = Set<ItemCollectionId>()
    private let fetchDisposable = MetaDisposable()
    private let evictTimer = MetaDisposable()
    private var evictScheduled = false
    private var cachedSets: (slicesVersion: Int, refsVersion: Int, loaded: Set<Int>, present: Set<Int>)?
    private var lastPlanned: (minY: CGFloat, slicesVersion: Int, refsVersion: Int, direction: String, inFlight: Int)?
    private var pendingTarget: CGRect?
    private var waiters: [Waiter] = []
    var isActive: () -> Bool = { true }

    init(source: EmojiesLoomSession.Collections, snapshot: @escaping () -> Snapshot, apply: @escaping ([EmojiPanelFetchedSlice], Set<ItemCollectionId>) -> Void) {
        self.source = source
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
            self.planner.setGeometry(layout, weights: refs.map(\.weight))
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
        self.planner.observe(offset: rect.minY, height: rect.height, time: CFAbsoluteTimeGetCurrent())
        self.viewport = rect
        self.replan()
    }

    func prioritize(_ rect: CGRect, completion: (() -> Void)? = nil) {
        let groups = self.layout.count == self.refs.count ? self.planner.missingGroups(rect, loaded: self.sets().loaded) : []
        let missing = Set(groups.map { self.refs[$0].id })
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
            let timer = (Signal<Void, NoError>.complete() |> delay(timeout, queue: Queue.mainQueue())).start(completed: {
                if !delivered.swap(true) {
                    subscriber.putNext([])
                    subscriber.putCompletion()
                }
            })
            self.fetchDisposable.set((EmojiPanelWindowData.fetch(self.source, refs: refs) |> deliverOnMainQueue).start(next: { [weak self] result in
                timer.dispose()
                let late = delivered.swap(true)
                if !late {
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
                self?.complete(batch: refs, result: result, applies: late)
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
        self.indexById = [:]
        self.refsVersion += 1
        self.layout = PanelSkeletonLayout()
        self.viewport = nil
        self.planner.reset()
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

    private func complete(batch: [EmojiPanelWindowRef], result: [EmojiPanelFetchedSlice], applies: Bool) {
        for ref in batch {
            self.inFlight.remove(ref.id)
        }
        self.gate.reset()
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
        let motion = self.planner.motion
        let idle = now - motion.changedAt >= 0.5
        let allowEvict = target == nil && idle
        let direction = target != nil ? "none" : motion.direction
        let snapshotVersion = self.snapshot().version
        if target == nil, !force, let last = self.lastPlanned, last.slicesVersion == snapshotVersion, last.refsVersion == self.refsVersion, last.direction == direction, last.inFlight == self.inFlight.count, abs(last.minY - viewport.minY) < viewport.height * 0.1 {
            return
        }
        if allowEvict {
            self.planner.stopVelocity()
        }
        let sets = self.sets()
        var inFlight = Set<Int>()
        for id in self.inFlight {
            if let index = self.indexById[id] {
                inFlight.insert(index)
            }
        }
        let plan = self.planner.plan(viewport: viewport, direction: direction, speed: target != nil || allowEvict ? 0 : motion.speed,
                                     loaded: sets.loaded, present: sets.present, inFlight: inFlight, allowEvict: allowEvict)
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
            let wait = max(0.05, 0.5 - (now - motion.changedAt))
            self.evictTimer.set((Signal<Void, NoError>.complete() |> delay(wait, queue: Queue.mainQueue())).start(completed: { [weak self] in
                self?.evictScheduled = false
                self?.replan(force: true)
            }))
        }
        guard !plan.batch.isEmpty else {
            return
        }
        guard self.gate.begin() else {
            if let target {
                self.pendingTarget = target
            }
            return
        }
        let batch = plan.batch.map { self.refs[$0] }
        for ref in batch {
            self.inFlight.insert(ref.id)
        }
        self.lastPlanned = nil
        self.fetchDisposable.set((EmojiPanelWindowData.fetch(self.source, refs: batch) |> deliverOnMainQueue).start(next: { [weak self] result in
            self?.complete(batch: batch, result: result, applies: true)
        }))
    }
}
