import Foundation
import NewsRules
import SwiftSignalKit
import TelegramTheme

let newsReaderQueue = Queue(name: "NewsReaderPrepare", qos: .userInitiated)

struct NewsReaderPriority {
    var identities = Set<String>()
    var anchor: String?
    var near: String?
    var restoresAll = false
}

struct NewsReaderPrepared {
    let update: NewsFeedUpdate
    let feed: Int
    let pending: Int
    let created: Int
    let reused: Int
    let windowed: Bool
    let background: Set<AnyHashable>
    let switchesMode: Bool
}

struct NewsReaderBand {
    var anchor: String?
    var visible = Set<String>()
    var screen: CGFloat = 0
}

struct NewsReaderShadow {
    let pending: Int
    let measured: Int
    let rows: Int
    let payloads: Int
    let ms: Double
}

final class NewsReaderPreparer {
    typealias Wrapped = AppearanceWrapperEntry<NewsEntry>

    private struct Key: Hashable {
        let feed: Int
        let id: AnyHashable
        let mode: Int
    }

    private struct Cached {
        let entry: Wrapped
        let row: NewsRow
        var stamp: Int
    }

    private enum Plan {
        case ready
        case create
        case later
    }

    static let firstWindow = 15
    static let batch = 60
    static let smallChange = 12
    static let defaultCacheLimit = 800
    static let builtScreens: CGFloat = 3
    static let builtAround = 2
    static let fallbackScreen: CGFloat = 800
    static let bandAbove: CGFloat = 1
    static let bandBelow: CGFloat = 2

    private let generation: Atomic<Int>
    private let cacheLimit: Int
    private let makeRow: (NewsEntry, NSSize) -> NewsRow
    private var shown: [Wrapped] = []
    private var shownFeed: Int?
    private var shownMode: NewsDisplayMode?
    private var mergedMode: NewsDisplayMode?
    private var cache: [Key: Cached] = [:]
    private var shadowAttempted = Set<Key>()
    private var shadowWidth: CGFloat = 0
    private static let shadowMinimum = 4
    private var stamp = 0

    init(generation: Atomic<Int>, cacheLimit: Int = NewsReaderPreparer.defaultCacheLimit, makeRow: @escaping (NewsEntry, NSSize) -> NewsRow) {
        self.generation = generation
        self.cacheLimit = cacheLimit
        self.makeRow = makeRow
    }

    private static func key(_ entry: Wrapped, feed: Int) -> Key {
        Key(feed: feed, id: entry.entry.stableId, mode: displayMode(entry.entry)?.rawValue ?? -1)
    }

    private static func identity(_ entry: NewsEntry) -> String? {
        switch entry.content {
        case let .post(post, _, _, _), let .feedback(post, _, _, _):
            return post.identity
        default:
            return nil
        }
    }

    private static func displayMode(_ entry: NewsEntry) -> NewsDisplayMode? {
        if case let .post(post, _, _, _) = entry.content {
            return post.displayMode
        }
        return nil
    }

    private static func displaying(_ entry: Wrapped, _ mode: NewsDisplayMode) -> Wrapped? {
        guard case let .post(post, isActive, hidesSeparator, feedback) = entry.entry.content else { return nil }
        var shownPost = post
        shownPost.displayMode = mode
        return Wrapped(entry: NewsEntry(index: entry.entry.index, content: .post(post: shownPost, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback)), appearance: entry.appearance)
    }

    func dropCachedRows() {
        cache.removeAll()
    }

    func noteMerged(_ mode: NewsDisplayMode) {
        mergedMode = mode
    }

    func releasePayloads(keeping kept: Set<AnyHashable>) -> Int {
        var released = 0
        for value in cache.values {
            guard let post = value.row as? NewsPostRowItem, post.hasPayload, !kept.contains(post.stableId) else { continue }
            post.releasePayload()
            released += 1
        }
        return released
    }

    func dropOtherMode() -> Int {
        guard let mode = shownMode else { return 0 }
        let before = cache.count
        cache = cache.filter { $0.key.mode == mode.rawValue }
        shadowAttempted.removeAll()
        return before - cache.count
    }

    func forgetShown() {
        shown = []
        shownFeed = nil
        shownMode = nil
        mergedMode = nil
    }

    private func cached(_ entry: Wrapped, feed: Int) -> NewsRow? {
        let key = NewsReaderPreparer.key(entry, feed: feed)
        guard var found = cache[key], found.entry.isValueEqual(to: entry) else { return nil }
        stamp += 1
        found.stamp = stamp
        cache[key] = found
        return found.row
    }

    private func store(_ entry: Wrapped, row: NewsRow, feed: Int) {
        stamp += 1
        cache[NewsReaderPreparer.key(entry, feed: feed)] = Cached(entry: entry, row: row, stamp: stamp)
    }

    private func evict(keeping shown: [Wrapped], feed: Int) {
        guard cache.count > cacheLimit else { return }
        var kept = Set<Key>()
        kept.reserveCapacity(shown.count * 2)
        for entry in shown {
            let key = NewsReaderPreparer.key(entry, feed: feed)
            kept.insert(key)
            if let mode = NewsDisplayMode(rawValue: key.mode) {
                kept.insert(Key(feed: feed, id: key.id, mode: mode.other.rawValue))
            }
        }
        let candidates = cache.filter { !kept.contains($0.key) }.sorted { $0.value.stamp < $1.value.stamp }
        var excess = cache.count - max(cacheLimit, kept.count)
        for (key, _) in candidates where excess > 0 {
            cache[key] = nil
            excess -= 1
        }
    }

    private func band(_ entries: [Wrapped], mode: NewsDisplayMode, feed: Int, request: NewsReaderBand) -> Set<String> {
        var identities = request.visible
        guard !entries.isEmpty else { return identities }
        let screen = request.screen > 0 ? request.screen : NewsReaderPreparer.fallbackScreen
        let anchorIndex = request.anchor.flatMap { anchor in entries.firstIndex { NewsReaderPreparer.identity($0.entry) == anchor } }
            ?? entries.firstIndex { NewsReaderPreparer.identity($0.entry).map(request.visible.contains) == true } ?? 0
        let estimate: CGFloat = mode == .expanded ? screen / 2 : 90
        func height(_ entry: Wrapped) -> CGFloat {
            guard case .post = entry.entry.content else { return 0 }
            return cache[Key(feed: feed, id: entry.entry.stableId, mode: mode.rawValue)]?.row.height ?? estimate
        }
        func collect(from start: Int, step: Int, distance: CGFloat) {
            var covered: CGFloat = 0
            var index = start
            while entries.indices.contains(index), covered < distance {
                if let identity = NewsReaderPreparer.identity(entries[index].entry) { identities.insert(identity) }
                covered += height(entries[index])
                index += step
            }
        }
        collect(from: anchorIndex, step: 1, distance: screen * NewsReaderPreparer.bandBelow)
        collect(from: anchorIndex - 1, step: -1, distance: screen * NewsReaderPreparer.bandAbove)
        return identities
    }

    func prepare(_ entries: [NewsEntry], appearance: Appearance, feed: Int, priority: NewsReaderPriority, band request: NewsReaderBand, initialSize: NSSize) -> NewsReaderPrepared? {
        shadowAttempted.removeAll()
        let startedGeneration = generation.with { $0 }
        let feedChanged = shownFeed != feed
        let windowed = feedChanged || shown.isEmpty
        let target = entries.map { Wrapped(entry: $0, appearance: appearance) }
        let targetMode = target.lazy.compactMap { NewsReaderPreparer.displayMode($0.entry) }.first
        let switching = !windowed && shownMode != nil && targetMode != nil && targetMode != shownMode
        let shownById = feedChanged ? [:] : Dictionary(shown.map { ($0.entry.stableId, $0) }, uniquingKeysWith: { $1 })
        let anchorIdentity = windowed ? priority.anchor : priority.near
        let anchor = anchorIdentity.flatMap { anchor in target.firstIndex { NewsReaderPreparer.identity($0.entry) == anchor } } ?? 0
        let windowStart = windowed ? max(0, anchor - 3) : 0
        let windowEnd = windowed ? windowStart + NewsReaderPreparer.firstWindow : 0
        let urgent = windowed || switching

        var plans: [Plan] = []
        plans.reserveCapacity(target.count)
        var later: [Int] = []
        for (position, entry) in target.enumerated() {
            let old = shownById[entry.entry.stableId]
            if old?.isValueEqual(to: entry) == true || cache[NewsReaderPreparer.key(entry, feed: feed)]?.entry.isValueEqual(to: entry) == true {
                plans.append(.ready)
                continue
            }
            let identity = NewsReaderPreparer.identity(entry.entry)
            let wanted = switching || identity == nil || (position >= windowStart && position < windowEnd) || identity.map { priority.identities.contains($0) } == true
            if wanted {
                plans.append(.create)
            } else {
                plans.append(.later)
                later.append(position)
            }
        }
        var background = Set<AnyHashable>()
        var picked: ArraySlice<Int> = []
        if priority.restoresAll || (!urgent && plans.reduce(0) { $1 == .create ? $0 + 1 : $0 } + later.count <= NewsReaderPreparer.smallChange) {
            picked = later[...]
        } else if !urgent {
            picked = later.sorted { abs($0 - anchor) < abs($1 - anchor) }.prefix(NewsReaderPreparer.batch)
        }
        for position in picked {
            plans[position] = .create
            background.insert(target[position].entry.stableId)
        }

        var result: [Wrapped] = []
        result.reserveCapacity(target.count)
        var pending = 0
        for (position, entry) in target.enumerated() {
            switch plans[position] {
            case .ready, .create:
                result.append(entry)
            case .later:
                pending += 1
                if let old = shownById[entry.entry.stableId] {
                    result.append(old)
                }
            }
        }

        let switchBand = switching ? band(result, mode: targetMode ?? .expanded, feed: feed, request: request) : []
        var released = background
        if !released.isEmpty {
            let screen = initialSize.height > 0 ? initialSize.height : NewsReaderPreparer.fallbackScreen
            var top: CGFloat = 0
            for entry in result {
                guard top < screen * NewsReaderPreparer.builtScreens else { break }
                released.remove(entry.entry.stableId)
                top += cache[NewsReaderPreparer.key(entry, feed: feed)]?.row.height ?? screen / 3
            }
            for identity in [priority.anchor, priority.near].compactMap({ $0 }) {
                guard let index = result.firstIndex(where: { NewsReaderPreparer.identity($0.entry) == identity }) else { continue }
                for position in max(0, index - NewsReaderPreparer.builtAround) ... min(result.count - 1, index + NewsReaderPreparer.builtAround) {
                    released.remove(result[position].entry.stableId)
                }
            }
        }

        let left = shown
        let diff = newsStableDiff(left: left, right: result, id: { $0.entry.stableId })
        var created = 0
        var reused = 0
        var aborted = false
        let width = initialSize.width
        func inBand(_ entry: Wrapped) -> Bool {
            NewsReaderPreparer.identity(entry.entry).map(switchBand.contains) == true
        }
        func row(_ entry: Wrapped) -> NewsRow? {
            if let found = cached(entry, feed: feed) {
                reused += 1
                if switching, let post = found as? NewsPostRowItem {
                    if post.width != width {
                        _ = post.makeSize(width)
                        if !inBand(entry) { post.releasePayload() }
                    } else if !post.hasPayload, inBand(entry) {
                        post.attachPayload(post.makePayload(width: width))
                    }
                }
                return found
            }
            if generation.with({ $0 }) != startedGeneration {
                aborted = true
                return nil
            }
            let made: NewsRow
            if switching, let targetMode, let old = shownById[entry.entry.stableId], NewsReaderPreparer.displaying(old, targetMode)?.isValueEqual(to: entry) == true,
               let shownRow = cache[NewsReaderPreparer.key(old, feed: feed)]?.row as? NewsPostRowItem {
                made = shownRow.sibling(displaying: targetMode)
            } else {
                made = makeRow(entry.entry, initialSize)
            }
            _ = made.makeSize(width)
            if let post = made as? NewsPostRowItem, switching ? !inBand(entry) : released.contains(entry.entry.stableId) {
                post.releasePayload()
            }
            store(entry, row: made, feed: feed)
            created += 1
            return made
        }
        func makeChanges(_ changes: [(Int, Wrapped)]) -> [(Int, NewsRow)] {
            var rows: [(Int, NewsRow)] = []
            rows.reserveCapacity(changes.count)
            for (index, entry) in changes {
                guard let made = row(entry) else { break }
                rows.append((index, made))
            }
            return rows
        }
        let inserted = makeChanges(diff.inserted)
        guard !aborted else { return nil }
        let updated = makeChanges(diff.updated)
        guard !aborted else { return nil }
        let scroll: NewsFeedScroll
        if feedChanged, !priority.restoresAll {
            scroll = .top
        } else {
            scroll = newsFeedScroll(.keep, leftIds: left.map { newsBaseIdentity($0.entry.stableId) }, rightIds: result.map { newsBaseIdentity($0.entry.stableId) }, preservesPrepends: true)
        }
        shown = result
        shownFeed = feed
        shownMode = result.lazy.compactMap { NewsReaderPreparer.displayMode($0.entry) }.first ?? shownMode
        evict(keeping: result, feed: feed)
        return NewsReaderPrepared(update: NewsFeedUpdate(deleted: diff.deleted, inserted: inserted, updated: updated, scroll: scroll), feed: feed, pending: pending, created: created, reused: reused, windowed: windowed, background: background, switchesMode: switching)
    }

    func prepareOtherMode(band request: NewsReaderBand, budget: TimeInterval, initialSize: NSSize) -> NewsReaderShadow {
        let started = ProcessInfo.processInfo.systemUptime
        guard let feed = shownFeed, let mode = shownMode, mergedMode == mode, !shown.isEmpty, initialSize.width > 0 else {
            return NewsReaderShadow(pending: 0, measured: 0, rows: 0, payloads: 0, ms: 0)
        }
        let other = mode.other
        let width = initialSize.width
        let wanted = band(shown, mode: other, feed: feed, request: request)
        let anchorIndex = request.anchor.flatMap { anchor in shown.firstIndex { NewsReaderPreparer.identity($0.entry) == anchor } } ?? 0
        if shadowWidth != width {
            shadowWidth = width
            shadowAttempted.removeAll()
        }
        var pending = 0
        var measured = 0
        func claim(_ key: Key, overBudget: Bool) -> Bool {
            guard !shadowAttempted.contains(key) else { return false }
            if overBudget {
                pending += 1
                return false
            }
            shadowAttempted.insert(key)
            return true
        }
        for step in 0 ..< shown.count * 2 {
            let index = step % 2 == 0 ? anchorIndex + step / 2 : anchorIndex - (step + 1) / 2
            guard index >= 0, index < shown.count else { continue }
            let entry = shown[index]
            guard let flipped = NewsReaderPreparer.displaying(entry, other), let identity = NewsReaderPreparer.identity(entry.entry) else { continue }
            let inBand = wanted.contains(identity)
            let key = NewsReaderPreparer.key(flipped, feed: feed)
            let overBudget = measured >= NewsReaderPreparer.shadowMinimum && ProcessInfo.processInfo.systemUptime - started >= budget
            if let found = cache[key], found.entry.isValueEqual(to: flipped), let post = found.row as? NewsPostRowItem {
                if post.width != width || (inBand && !post.hasPayload) {
                    guard claim(key, overBudget: overBudget) else { continue }
                    if post.width != width {
                        _ = post.makeSize(width)
                    } else {
                        post.attachPayload(post.makePayload(width: width))
                    }
                    measured += 1
                }
                if !inBand, post.hasPayload {
                    post.releasePayload()
                }
                continue
            }
            guard claim(key, overBudget: overBudget) else { continue }
            let made: NewsRow
            if let shownRow = cache[NewsReaderPreparer.key(entry, feed: feed)]?.row as? NewsPostRowItem, shownRow.stableId == entry.entry.stableId {
                made = shownRow.sibling(displaying: other)
            } else {
                made = makeRow(flipped.entry, initialSize)
            }
            _ = made.makeSize(width)
            if !inBand, let post = made as? NewsPostRowItem {
                post.releasePayload()
            }
            store(flipped, row: made, feed: feed)
            measured += 1
        }
        let others = cache.lazy.filter { $0.key.feed == feed && $0.key.mode == other.rawValue }
        let payloads = others.filter { ($0.value.row as? NewsPostRowItem)?.hasPayload == true }.count
        return NewsReaderShadow(pending: pending, measured: measured, rows: others.count, payloads: payloads, ms: (ProcessInfo.processInfo.systemUptime - started) * 1000)
    }
}
