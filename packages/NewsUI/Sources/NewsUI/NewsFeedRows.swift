import Foundation
import LoomAppKit
import InputDataUI
import TelegramUtils
import TelegramContext
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
import LoomUI
import NewsRules
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import TelegramMedia

final class NewsFeedRows {
    struct Visible {
        let viewport: CGRect
        let rows: [(item: NewsRow, frame: CGRect)]
    }

    private struct RowEphemeral {
        var feedbackTimes: NewsFeedbackTimes?
        var interestToggles: [Int32: NewsInterestToggle]?
        var interestTap: (id: Int32, origin: CGPoint)?
        var postTimes: NewsPostRowTimes?
        var morphUntil: Double?
        var fresh: NewsPostFresh?
        var burst: NewsPostBurst?
        var reactionPulse: NewsReactionPulse?
        var fileProgress: [Int: Double]?
        var concealedReaction: String?
        var cascade: NewsPostCascade?
        var galleryImages: [String]?
        var postCache: PostCacheEntry?
        var restoredCache: (item: NewsPostRowItem, width: CGFloat, value: Value)?
    }

    private struct StubSource {
        let post: NewsPostRowItem
        let times: NewsPostRowTimes
        let state: NewsPostRowState?
        let rowWidth: CGFloat
    }

    private struct PostCacheEntry {
        let item: NewsPostRowItem
        let width: CGFloat
        let times: NewsPostRowTimes
        let state: NewsPostRowState
        let theme: ObjectIdentifier
        let value: Value
    }

    static let keyStride = 1 << 24
    static let recordBudget: CFTimeInterval = 0.004
    static let menuDismissGrace: CFTimeInterval = 0.4
    static let readerFeedbackDelay: Double = 0.15
    private static let measuredViewportMargin: CGFloat = 200
    private static let cascadeLifetime: Double = 1.2
    private static let elementPrefix = "news_row_"

    static func scope(of key: Int) -> Int { key / keyStride }
    static func elementId(_ key: Int) -> String { "\(elementPrefix)\(key)" }
    static func blockElementId(_ key: Int) -> String { "news_post_block_\(key)" }
    static func galleryElementId(_ key: Int) -> String { "news_gallery_\(key)" }
    static func tileElementId(_ key: Int, _ index: Int) -> String { "news_tile_\(key)_\(index)" }
    static func reactionElementId(_ key: Int, _ chip: String) -> String { "news_reaction_\(key)_\(chip)" }
    static let avatarFont: (CGSize) -> LoomFont = { .avatar($0.width <= NewsPostRowItem.avatarSize ? 8 : $0.width >= 36 ? 16 : 9) }

    static func rowKey(elementId id: String) -> Int? {
        id.hasPrefix(elementPrefix) ? Int(id.dropFirst(elementPrefix.count)) : nil
    }

    let scope: Int
    let scrollId: String
    var animatesMorph: () -> Bool = { true }
    var defersOffscreenWidth = false
    var quietRows = Set<AnyHashable>()
    var eagerBudget: CFTimeInterval = recordBudget
    var buildRange: Range<CGFloat>?
    var keepRange: Range<CGFloat>?
    var preparedRange: (range: Range<CGFloat>, until: CFTimeInterval)?
    var headKeep: CGFloat = 0
    var dropsAll = false
    var viewportRange: Range<CGFloat>?
    var leadsDown = true
    var republish: (() -> Void)?
    var galleryMoved: (() -> Void)?
    var avatarPlan: [AnyHashable: NewsStickyAvatars.RowAvatar] = [:]
    var accountMedia: LoomNativeControlFactory?

    private(set) var modeSwitches = 0
    private(set) var recordsBuilt = 0
    private(set) var evictedCount = 0
    private(set) var releasedCount = 0
    private(set) var stubbedKeys = Set<Int>()
    private(set) var lazyKeys = Set<Int>()
    private(set) var avatars: (any LoomPeerAvatarSource)?
    private(set) var images = NewsRowImages(fallback: nil)

    private var keys: [AnyHashable: Int] = [:]
    private var nextKey = 0
    private var order: [Int] = []
    private var items: [Int: NewsRow] = [:]
    private var rowState: [Int: RowEphemeral] = [:]
    private var fileFetches: [String: DisposableSet] = [:]
    private var landings: [Int: NewsReactionLandingRequest] = [:]
    private var stubSources: [Int: StubSource] = [:]
    private var published: [Value] = []
    private var publishedIndex: [Int: Int] = [:]
    private var heightChanged = false
    private var menuShown = false
    private var menuClosedAt: CFTimeInterval = 0
    private var refreshes = 0
    private var releaseAt: Double?
    private var scrollObserver: Int?
    private var reactionIconNames: [MessageReaction.Reaction: String] = [:]
    private var reactionIconFiles: ObjectIdentifier?
    private let slots = NSHashTable<NewsPostSlotControl>.weakObjects()
    private let lock = NSLock()
    private lazy var landingTimer = NewsDeadlineTimer { [weak self] in self?.checkLandings() }
    private lazy var releaseTimer = NewsDeadlineTimer { [weak self] in
        self?.releaseAt = nil
        self?.republish?()
    }
    private lazy var reactionAccess: NewsReactionAccessCache = {
        let cache = NewsReactionAccessCache()
        cache.loaded = { [weak self] in DispatchQueue.main.async { self?.republish?() } }
        return cache
    }()

    init(scope: Int = 0, scrollId: String = "feed0", keyOffset: Int = 0) {
        self.scope = scope
        self.scrollId = scrollId
        nextKey = scope * Self.keyStride + keyOffset
    }

    deinit {
        if let id = scrollObserver { view?.removeScrollObserver(id) }
    }

    weak var view: LoomView? {
        didSet {
            guard oldValue !== view else { return }
            if let id = scrollObserver { oldValue?.removeScrollObserver(id) }
            scrollObserver = nil
            attachScrollObserver()
            if let view, let files = LoomScreenController.owner(of: view)?.stickerFiles {
                NewsReactionAccessCache.iconFiles.values.forEach { _ = files.register($0) }
            }
        }
    }

    var scrolled: (() -> Void)? { didSet { attachScrollObserver() } }
    var suppressesOpenAfterMenu: Bool { menuShown || ProcessInfo.processInfo.systemUptime - menuClosedAt < Self.menuDismissGrace }

    func takeHeightChange() -> Bool {
        defer { heightChanged = false }
        return heightChanged
    }

    func beginModeSwitch() {
        lock.lock()
        modeSwitches += 1
        for key in rowState.keys { rowState[key]?.fresh = nil }
        lock.unlock()
    }

    func share(avatars: (any LoomPeerAvatarSource)?, images: NewsRowImages) {
        self.avatars = avatars
        self.images = images
        lock.lock()
        for key in rowState.keys { rowState[key]?.postCache = nil }
        lock.unlock()
    }

    private func viewportBand() -> Range<CGFloat>? {
        guard let view, let scroll = view.scrollElement(id: scrollId), scroll.frame.height > 0 else { return nil }
        let top = scroll.scrollOffset.y - scroll.contentInsetTop - Self.measuredViewportMargin
        return top ..< top + scroll.frame.height + Self.measuredViewportMargin * 2
    }

    func keepingScrollPosition(_ update: () -> Void) {
        guard let view, let scroll = view.scrollElement(id: scrollId), let anchor = view.scrollPosition(of: scroll) else {
            update()
            return
        }
        view.setScrollPosition(anchor, in: scroll, updateImmediately: false)
        update()
        if let placed = view.scrollPosition(of: scroll), placed.key == anchor.key, abs(placed.offset - anchor.offset) < 0.5 {
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
        }
    }

    static func heightHint(_ row: Value) -> CGFloat? {
        guard case let .record(record) = row, let kind = record["kind"]?.asString, kind == "post" || kind == "stub", let height = record["height"]?.asDouble else { return nil }
        return CGFloat(height)
    }

    static func headerStub(key: Int, post: NewsPostRowItem, selection: Bool = true) -> Value {
        var fields = post.headerFields(showsSelection: selection)
        fields["key"] = .int(key)
        fields["kind"] = .string("stub")
        fields["height"] = .double(Double(post.height))
        fields["avatar"] = .string(LoomPeerAvatars.name(post.post.peer.id))
        return .record(LoomRecord(fields))
    }

    static func stubRecord(key: Int, height: CGFloat) -> Value {
        .record(LoomRecord(["key": .int(key), "kind": .string("stub"), "height": .double(Double(height))]))
    }

    private func makeHeaderStub(key: Int, post: NewsPostRowItem, rowWidth: CGFloat, selection: Bool) -> Value {
        rowState[key]?.postCache = nil
        lazyKeys.remove(key)
        stubbedKeys.insert(key)
        stubSources[key] = StubSource(post: post, times: rowState[key]?.postTimes ?? NewsPostRowTimes(), state: nil, rowWidth: rowWidth)
        if post.hasPayload {
            releasedCount += 1
            post.releasePayload()
        }
        return Self.headerStub(key: key, post: post, selection: selection)
    }

    func patchHeaderStubs(count: Int, deleted: [Int], inserted: [(Int, NewsRow)], updated: [(Int, NewsRow)]) -> [Value]? {
        lock.lock()
        guard dropsAll, published.count == count, order.count == count,
              deleted.allSatisfy({ $0 < count }), Set(deleted).count == deleted.count,
              inserted.allSatisfy({ $0.1 is NewsPostRowItem }), updated.allSatisfy({ $0.1 is NewsPostRowItem }) else {
            lock.unlock()
            return nil
        }
        var records = published
        var keyOrder = order
        var removed: [Int] = []
        for index in deleted.sorted(by: >) {
            removed.append(keyOrder[index])
            records.remove(at: index)
            keyOrder.remove(at: index)
        }
        var peers: [Peer] = []
        func stub(_ post: NewsPostRowItem) -> (Int, Value) {
            let key = ensureKey(for: post.stableId)
            items[key] = post
            peers.append(post.post.peer)
            return (key, makeHeaderStub(key: key, post: post, rowWidth: post.width, selection: false))
        }
        for (index, item) in inserted.sorted(by: { $0.0 < $1.0 }) {
            guard let post = item as? NewsPostRowItem else { continue }
            let (key, record) = stub(post)
            let at = min(index, records.count)
            records.insert(record, at: at)
            keyOrder.insert(key, at: at)
        }
        for (index, item) in updated where index < records.count {
            guard let post = item as? NewsPostRowItem else { continue }
            let (key, record) = stub(post)
            records[index] = record
            keyOrder[index] = key
        }
        if !removed.isEmpty {
            let alive = Set(keyOrder)
            for key in removed where !alive.contains(key) {
                if let item = items[key], keys[item.stableId] == key { keys[item.stableId] = nil }
                items[key] = nil
                stubbedKeys.remove(key)
                stubSources[key] = nil
                lazyKeys.remove(key)
                rowState[key] = nil
            }
        }
        storeRecords(records, order: keyOrder, reindexes: !removed.isEmpty || !inserted.isEmpty)
        let liveRows = removed.isEmpty ? nil : Set(keyOrder).subtracting(stubbedKeys)
        lock.unlock()
        if let liveRows { images.retain(rows: liveRows, scope: scope) }
        if !peers.isEmpty { avatars?.update(peers) }
        return records
    }

    private func keptHeaderStub(key: Int, post: NewsPostRowItem) -> Value? {
        guard stubbedKeys.contains(key), let index = publishedIndex[key], index < published.count,
              case let .record(fields) = published[index], fields["kind"]?.asString == "stub", fields["identity"] != nil,
              fields["height"]?.asDouble == Double(post.height), fields["selected"]?.isTruthy == (!dropsAll && post.isActive),
              fields["active"]?.isTruthy == (!dropsAll && post.usesSelectedForeground) else { return nil }
        return published[index]
    }

    private func ensureKey(for stableId: AnyHashable) -> Int {
        if let key = keys[stableId] { return key }
        nextKey += 1
        keys[stableId] = nextKey
        return nextKey
    }

    private func storeRecords(_ records: [Value], order: [Int], reindexes: Bool) {
        published = records
        if reindexes || order != self.order {
            publishedIndex = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        self.order = order
    }

    private func buildPostRecord(key: Int, source: StubSource, theme currentTheme: ObjectIdentifier) -> Value {
        let post = source.post
        let heightBefore = post.height
        if source.rowWidth > 0 { _ = post.makeSize(source.rowWidth) }
        images.replace(row: key, specs: post.imageSpecs)
        rowState[key, default: RowEphemeral()].galleryImages = post.galleryTileNames
        let state = source.state ?? deferredState(key: key, post: post)
        let value = post.record(key: key, width: source.rowWidth, times: source.times, avatar: LoomPeerAvatars.name(post.post.peer.id), state: state)
        recordsBuilt += 1
        if post.height != heightBefore {
            heightChanged = true
            newsJumpNote("\(scrollId) record height \(post.post.identity) \(Int(heightBefore))->\(Int(post.height))")
        }
        rowState[key, default: RowEphemeral()].postCache = PostCacheEntry(item: post, width: source.rowWidth, times: source.times, state: state, theme: currentTheme, value: value)
        stubbedKeys.remove(key)
        stubSources[key] = nil
        return value
    }

    private static func payloadWidth(_ source: StubSource) -> CGFloat {
        source.rowWidth > 0 ? source.rowWidth : (source.post.payloadWidth ?? source.post.width)
    }

    private func buildPayloadOnMain(_ post: NewsPostRowItem, width: CGFloat, reason: String) {
        let heightBefore = post.height
        post.buildPayload(width: width, reason: reason)
        if post.height != heightBefore {
            heightChanged = true
            newsJumpNote("\(scrollId) payload main height \(post.post.identity) \(Int(heightBefore))->\(Int(post.height))")
        }
    }

    private func isOutsideKeep(top: CGFloat, height: CGFloat) -> Bool {
        guard let keep = keepRange, top >= headKeep else { return false }
        if let prepared = preparedRange, ProcessInfo.processInfo.systemUptime < prepared.until, top + height > prepared.range.lowerBound, top < prepared.range.upperBound { return false }
        return top + height < keep.lowerBound || top > keep.upperBound
    }

    private func isVisible(top: CGFloat, height: CGFloat) -> Bool {
        viewportRange.map { top < $0.upperBound && top + height > $0.lowerBound } ?? false
    }

    func payloadJobs(_ candidates: [NewsRow]) -> [NewsPayloadPrefetcher.Job] {
        lock.lock()
        defer { lock.unlock() }
        return candidates.compactMap { row in
            guard let key = keys[row.stableId], stubbedKeys.contains(key), let source = stubSources[key], source.post === row, !source.post.hasPayload else { return nil }
            return NewsPayloadPrefetcher.Job(key: key, item: source.post, width: Self.payloadWidth(source))
        }
    }

    func awaitsPayload(_ job: NewsPayloadPrefetcher.Job) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard stubbedKeys.contains(job.key), let source = stubSources[job.key], source.post === job.item, !job.item.hasPayload else { return false }
        return Self.payloadWidth(source) == job.width
    }

    func attachPayloadsOnMain(_ keys: [Int], reason: String) {
        lock.lock()
        let jobs: [(post: NewsPostRowItem, width: CGFloat)] = keys.compactMap { key in
            guard stubbedKeys.contains(key), let source = stubSources[key], !source.post.hasPayload else { return nil }
            return (source.post, Self.payloadWidth(source))
        }
        lock.unlock()
        jobs.forEach { buildPayloadOnMain($0.post, width: $0.width, reason: reason) }
    }

    func refresh(keys refreshed: [Int]) -> [Value]? {
        lock.lock()
        var changed = false
        for key in refreshed {
            guard let index = publishedIndex[key], index < published.count, case var .record(fields) = published[index] else { continue }
            refreshes += 1
            fields["rev"] = .int(refreshes)
            published[index] = .record(fields)
            changed = true
        }
        let result = changed ? published : nil
        lock.unlock()
        return result
    }

    func drop(_ stableIds: [AnyHashable]) -> [Value]? {
        lock.lock()
        var dropped = 0
        for id in stableIds {
            guard let key = keys[id], rowState[key]?.morphUntil == nil, let post = items[key] as? NewsPostRowItem, !stubbedKeys.contains(key) else { continue }
            rowState[key]?.galleryImages = nil
            let stub = makeHeaderStub(key: key, post: post, rowWidth: post.width, selection: true)
            evictedCount += 1
            if let index = publishedIndex[key], index < published.count {
                published[index] = stub
                dropped += 1
            }
        }
        let result = dropped > 0 ? published : nil
        let kept = Set(order).subtracting(stubbedKeys)
        lock.unlock()
        if result != nil { images.retain(rows: kept, scope: scope) }
        return result
    }

    private func rebuildIfChanged(key: Int, post: NewsPostRowItem, index: Int, now: Double, theme currentTheme: ObjectIdentifier, nextRelease: inout Double?) -> Bool {
        let state = postState(key: key, post: post, now: now, firstTileVisible: true, nextRelease: &nextRelease)
        let times = rowState[key]?.postTimes ?? NewsPostRowTimes()
        let cached = rowState[key]?.postCache
        let width = cached?.width ?? post.width
        if let cached, cached.item === post, cached.times == times, cached.state == state, cached.theme == currentTheme {
            return false
        }
        published[index] = buildPostRecord(key: key, source: StubSource(post: post, times: times, state: state, rowWidth: width), theme: currentTheme)
        return true
    }

    func refreshAvatars(_ stableIds: Set<AnyHashable>) -> [Value]? {
        guard !stableIds.isEmpty else { return nil }
        let currentTheme = ObjectIdentifier(theme)
        var nextRelease: Double?
        var refreshed = 0
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        for id in stableIds {
            guard let key = keys[id], !stubbedKeys.contains(key), let post = items[key] as? NewsPostRowItem, post.hasPayload,
                  let index = publishedIndex[key], index < published.count else { continue }
            lazyKeys.remove(key)
            if rebuildIfChanged(key: key, post: post, index: index, now: now, theme: currentTheme, nextRelease: &nextRelease) {
                refreshed += 1
            }
        }
        let result = refreshed > 0 ? published : nil
        lock.unlock()
        if let nextRelease { scheduleRelease(at: nextRelease) }
        return result
    }

    func fill(priority: [Int], budget: CFTimeInterval) -> [Value]? {
        let started = ProcessInfo.processInfo.systemUptime
        let currentTheme = ObjectIdentifier(theme)
        var filled = 0
        var processed = 0
        var nextRelease: Double?
        lock.lock()
        for key in priority {
            if processed > 0, ProcessInfo.processInfo.systemUptime - started >= budget { break }
            if stubbedKeys.contains(key) {
                guard let source = stubSources[key], source.post.hasPayload, let index = publishedIndex[key], index < published.count else { continue }
                published[index] = buildPostRecord(key: key, source: source, theme: currentTheme)
                filled += 1
                processed += 1
            } else if lazyKeys.remove(key) != nil, let post = items[key] as? NewsPostRowItem, let index = publishedIndex[key], index < published.count {
                processed += 1
                if rebuildIfChanged(key: key, post: post, index: index, now: ProcessInfo.processInfo.systemUptime, theme: currentTheme, nextRelease: &nextRelease) {
                    filled += 1
                }
            }
        }
        let result = filled > 0 ? published : nil
        lock.unlock()
        if let nextRelease { scheduleRelease(at: nextRelease) }
        return result
    }

    static func peerDropTarget(in view: LoomView, atWindowPoint point: NSPoint, rows: (Int) -> NewsFeedRows?) -> (message: Message, chat: Peer, rect: NSRect)? {
        let local = view.convert(point, from: nil)
        guard view.bounds.contains(local),
              let row = view.deepestElement(at: local, where: { rowKey(elementId: $0.style.id) != nil }),
              let key = rowKey(elementId: row.style.id), let item = rows(key)?.postItem(key) else { return nil }
        let rect = view.convert(view.rect(of: row), to: nil).intersection(view.convert(view.visibleRect, to: nil))
        return rect.isEmpty ? nil : (item.post.message, item.post.peer, rect)
    }

    private func expiring<T>(_ path: WritableKeyPath<RowEphemeral, T?>, key: Int, now: Double, until: (T) -> Double, nextRelease: inout Double?) -> T? {
        guard let moment = rowState[key]?[keyPath: path] else { return nil }
        let end = until(moment)
        if end <= now {
            rowState[key]?[keyPath: path] = nil
            return nil
        }
        nextRelease = min(nextRelease ?? end, end)
        return moment
    }

    private func activeCascade(key: Int, now: Double, nextRelease: inout Double?) -> NewsPostCascade? {
        expiring(\.cascade, key: key, now: now, until: { $0.at + $0.delay + Self.cascadeLifetime }, nextRelease: &nextRelease)
    }

    @discardableResult
    func update(_ list: [NewsRow], width: CGFloat) -> [Value] {
        var ids: [Value] = []
        var live = Set<Int>()
        var order: [Int] = []
        var peers: [Peer] = []
        let now = ProcessInfo.processInfo.systemUptime
        var nextRelease: Double?
        var startedMorph = false
        let currentTheme = ObjectIdentifier(theme)
        let band = defersOffscreenWidth ? viewportBand() : nil
        var evicted = Set<Int>()
        var deferredPosts: [(index: Int, key: Int, source: StubSource, distance: CGFloat)] = []
        var rowTop: CGFloat = 0
        lock.lock()
        releasedCount = 0
        var previousReaderPosts = Set<String>()
        var previousReaderPanels: [String: Bool] = [:]
        for item in items.values {
            if let post = item as? NewsPostRowItem, post.isReader { previousReaderPosts.insert(post.post.identity) }
            else if let panel = item as? NewsPostFeedbackRowItem, panel.isReader { previousReaderPanels[panel.post.identity] = panel.isDone }
        }
        var swapsPanel = false
        var remainingPanels = Set(previousReaderPanels.keys)
        for item in list {
            if let panel = item as? NewsPostFeedbackRowItem, panel.isReader {
                remainingPanels.remove(panel.post.identity)
                if previousReaderPosts.contains(panel.post.identity) || (panel.isDone && previousReaderPanels[panel.post.identity] == false) { swapsPanel = true }
            } else if let post = item as? NewsPostRowItem, post.isReader, previousReaderPanels[post.post.identity] != nil {
                remainingPanels.remove(post.post.identity)
                swapsPanel = true
            }
            let itemTop = rowTop
            rowTop += item.height
            let keepsWidth = band.map { itemTop >= $0.upperBound || itemTop + item.height <= $0.lowerBound } ?? false
            let rowWidth = keepsWidth && item.isMeasured ? item.width : width
            let key = ensureKey(for: item.stableId)
            live.insert(key)
            order.append(key)
            let cascade = activeCascade(key: key, now: now, nextRelease: &nextRelease)
            if let feedback = item as? NewsPostFeedbackRowItem {
                var times = rowState[key]?.feedbackTimes ?? NewsFeedbackTimes()
                if let previous = items[key] as? NewsPostFeedbackRowItem, previous !== feedback {
                    times.advance(from: previous, to: feedback, now: ProcessInfo.processInfo.systemUptime)
                }
                rowState[key, default: RowEphemeral()].feedbackTimes = times
                peers.append(feedback.post.peer)
                ids.append(feedback.record(key: key, times: times, avatar: LoomPeerAvatars.name(feedback.post.peer.id), cascade: cascade?.value ?? .null, restored: restoredRecord(key: key, panel: feedback, width: rowWidth)))
            } else if let post = item as? NewsPostRowItem {
                let previous = items[key] as? NewsPostRowItem
                peers.append(post.post.peer)
                if rowState[key]?.morphUntil == nil, dropsAll || isOutsideKeep(top: itemTop, height: item.height) {
                    evicted.insert(key)
                    if previous === post, !post.hasPayload, let kept = keptHeaderStub(key: key, post: post) {
                        ids.append(kept)
                        continue
                    }
                    rowState[key]?.galleryImages = nil
                    ids.append(makeHeaderStub(key: key, post: post, rowWidth: rowWidth, selection: !dropsAll))
                    items[key] = item
                    continue
                }
                if previous === post, rowState[key]?.morphUntil == nil, let range = buildRange, itemTop + item.height < range.lowerBound || itemTop > range.upperBound,
                   let cached = rowState[key]?.postCache, cached.item === post, cached.width == rowWidth, cached.theme == currentTheme {
                    ids.append(cached.value)
                    lazyKeys.insert(key)
                    items[key] = item
                    continue
                }
                lazyKeys.remove(key)
                var firstTileVisible = true
                let expandsReaderText = post.isReader && previous?.isReader == true && previous?.post.isTextExpanded != post.post.isTextExpanded
                if let previous, previous !== post, post.post.animatesPresentation || expandsReaderText, !NewsMorphMotion.reducesMotion,
                   previous.post.displayMode != post.post.displayMode || previous.post.isTextExpanded != post.post.isTextExpanded {
                    rowState[key, default: RowEphemeral()].morphUntil = now + NewsMorphMotion.duration + 0.1
                    startedMorph = true
                    if previous.isExpanded {
                        firstTileVisible = (element(Self.galleryElementId(key))?.scrollOffset.x ?? previous.galleryOffset) < 1
                    }
                }
                if let previous, previous !== post, (rowState[key]?.morphUntil ?? 0) <= now { post.galleryOffset = previous.galleryOffset }
                var times = rowState[key]?.postTimes ?? NewsPostRowTimes()
                if let previous, previous !== post { times.advance(from: previous, to: post, now: now) }
                rowState[key, default: RowEphemeral()].postTimes = times
                func deferPost(outside range: Range<CGFloat>? = nil, state: NewsPostRowState? = nil) {
                    let distance: CGFloat = range.map { r in
                        let below = itemTop > r.upperBound
                        let gap = below ? itemTop - r.upperBound : r.lowerBound - (itemTop + item.height)
                        return below == leadsDown ? gap : gap * 4
                    } ?? 0
                    deferredPosts.append((ids.count, key, StubSource(post: post, times: times, state: state, rowWidth: rowWidth), distance))
                    ids.append(Self.headerStub(key: key, post: post))
                }
                if let range = buildRange, itemTop + item.height < range.lowerBound || itemTop > range.upperBound, rowState[key]?.postCache?.item !== post {
                    deferPost(outside: range)
                    items[key] = item
                    continue
                }
                let state = postState(key: key, post: post, now: now, firstTileVisible: firstTileVisible, nextRelease: &nextRelease)
                if let cached = rowState[key]?.postCache, cached.item === post, cached.width == rowWidth, cached.times == times, cached.state == state, cached.theme == currentTheme {
                    ids.append(cached.value)
                    stubbedKeys.remove(key)
                    stubSources[key] = nil
                } else if let range = buildRange, itemTop + item.height < range.lowerBound || itemTop > range.upperBound {
                    deferPost(outside: range, state: state)
                } else if !post.hasPayload, !isVisible(top: itemTop, height: item.height) {
                    deferPost()
                } else {
                    var builtState = state
                    if !post.hasPayload {
                        buildPayloadOnMain(post, width: rowWidth > 0 ? rowWidth : (post.payloadWidth ?? post.width), reason: "update")
                        builtState = postState(key: key, post: post, now: now, firstTileVisible: firstTileVisible, nextRelease: &nextRelease)
                    }
                    ids.append(buildPostRecord(key: key, source: StubSource(post: post, times: times, state: builtState, rowWidth: rowWidth), theme: currentTheme))
                }
            } else if let interests = item as? NewsInterestsRowItem {
                var toggles = rowState[key]?.interestToggles ?? [:]
                if let previous = items[key] as? NewsInterestsRowItem, previous !== interests {
                    let tap = rowState[key]?.interestTap
                    rowState[key]?.interestTap = nil
                    toggles.merge(interests.toggles(from: previous, now: ProcessInfo.processInfo.systemUptime, tap: tap)) { $1 }
                }
                rowState[key, default: RowEphemeral()].interestToggles = toggles
                ids.append(interests.record(key: key, width: rowWidth, toggles: toggles, cascade: cascade?.value ?? .null))
            } else {
                ids.append(Self.record(key, item, width: rowWidth))
            }
            items[key] = item
        }
        for (stableId, key) in keys where !live.contains(key) {
            keys[stableId] = nil
            items[key] = nil
            rowState[key] = nil
        }
        deferredPosts.sort { $0.distance < $1.distance }
        var builtDeferred = false
        for deferred in deferredPosts {
            if deferred.source.post.hasPayload, !builtDeferred || ProcessInfo.processInfo.systemUptime - now < eagerBudget {
                ids[deferred.index] = buildPostRecord(key: deferred.key, source: deferred.source, theme: currentTheme)
                builtDeferred = true
            } else {
                stubbedKeys.insert(deferred.key)
                stubSources[deferred.key] = deferred.source
            }
        }
        stubbedKeys.formIntersection(live)
        lazyKeys.formIntersection(live)
        evictedCount = evicted.count
        if stubSources.keys.contains(where: { !stubbedKeys.contains($0) }) {
            stubSources = stubSources.filter { stubbedKeys.contains($0.key) }
        }
        storeRecords(ids, order: order, reindexes: publishedIndex.count != order.count)
        lock.unlock()
        images.retain(rows: live.subtracting(evicted), scope: scope)
        if !peers.isEmpty { avatars?.update(peers) }
        if let nextRelease { scheduleRelease(at: nextRelease) }
        if startedMorph, animatesMorph() {
            view?.runtime.animateNextFlush(NewsMorphMotion.duration, curve: NewsMorphMotion.curve)
        } else if swapsPanel || !remainingPanels.isEmpty, !NewsMorphMotion.reducesMotion {
            view?.runtime.animateNextFlush(NewsMorphMotion.panelDuration, curve: NewsMorphMotion.panelCurve)
        }
        return ids
    }

    private func deferredState(key: Int, post: NewsPostRowItem) -> NewsPostRowState {
        let now = ProcessInfo.processInfo.systemUptime
        var nextRelease: Double?
        let state = postState(key: key, post: post, now: now, firstTileVisible: true, nextRelease: &nextRelease)
        if let nextRelease { DispatchQueue.main.async { [weak self] in self?.scheduleRelease(at: nextRelease) } }
        return state
    }

    private func postState(key: Int, post: NewsPostRowItem, now: Double, firstTileVisible: Bool, nextRelease: inout Double?) -> NewsPostRowState {
        let morph = expiring(\.morphUntil, key: key, now: now, until: { $0 }, nextRelease: &nextRelease)
        var state = NewsPostRowState()
        state.fresh = expiring(\.fresh, key: key, now: now, until: { $0.at + ($0.landing ? NewsPostRowItem.landingDuration : $0.delay + NewsPostRowItem.freshDuration) }, nextRelease: &nextRelease)
        state.burst = expiring(\.burst, key: key, now: now, until: { $0.at + NewsPostBurst.duration }, nextRelease: &nextRelease)
        state.reactionPulse = expiring(\.reactionPulse, key: key, now: now, until: { $0.at + NewsReactionPulse.duration }, nextRelease: &nextRelease)
        state.concealedReaction = rowState[key]?.concealedReaction
        state.files = rowState[key]?.fileProgress ?? [:]
        if post.isReader, post.expandedLayout?.reactions != nil || post.post.message.attributes.contains(where: { $0 is ReactionsMessageAttribute }) {
            state.canReact = reactionAccess.canReact(engine: post.context.engine, peerId: post.post.peer.id)
            state.reactionIcons = reactionIcons(post)
        }
        state.morphing = morph != nil
        state.switches = modeSwitches
        state.firstTileVisible = firstTileVisible
        state.cascade = activeCascade(key: key, now: now, nextRelease: &nextRelease)
        state.avatar = avatarPlan[post.stableId] ?? .own
        state.quiet = quietRows.contains(post.stableId)
        return state
    }

    func markFresh(_ runs: [[NewsRow]], now: Double, delay: Double, stagger: Double, landing: Bool = false) {
        lock.lock()
        var position = 0
        for run in runs {
            for (index, item) in run.enumerated() {
                guard let key = keys[item.stableId] else { continue }
                rowState[key, default: RowEphemeral()].fresh = NewsPostFresh(at: now, delay: delay + Double(position) * stagger, first: index == 0, last: index == run.count - 1, landing: landing)
                position += 1
            }
        }
        lock.unlock()
    }

    func markCascade(_ list: [NewsRow], now: Double, stagger: Double, maxIndex: Int) {
        lock.lock()
        for (index, item) in list.enumerated() {
            guard let key = keys[item.stableId] else { continue }
            rowState[key, default: RowEphemeral()].cascade = NewsPostCascade(at: now, delay: Double(min(index, maxIndex)) * stagger)
        }
        lock.unlock()
    }

    private func scheduleRelease(at time: Double) {
        if let releaseAt, releaseAt <= time, releaseAt > ProcessInfo.processInfo.systemUptime { return }
        releaseAt = time
        releaseTimer.schedule(after: max(0, time - ProcessInfo.processInfo.systemUptime) + 0.02)
    }

    private func postItem(_ key: Int) -> NewsPostRowItem? { row(forKey: key) as? NewsPostRowItem }

    func openPeer(_ key: Int) { postItem(key).map { $0.arguments.openPeer($0.post) } }
    func openTile(_ key: Int, _ index: Int) { postItem(key)?.openGallery(index) { [weak self] tile in self?.galleryProxy(key: key, index: tile) } }
    func menu(_ key: Int) -> Value {
        guard let item = postItem(key) else { return .list([]) }
        guard let view, let event = view.menuEvent, event.window === view.window,
              let hit = view.textLink(at: view.convert(event.locationInWindow, from: nil)),
              let info = item.expandedLayout?.body?.drawn?.linkInfo(hit.target) else { return item.menuData(key: key) }
        return .record(["key": .int(key), "linkTarget": .string(hit.target), "linkValue": .string(info.0),
                        "copyTitle": .string(info.1), "protected": .bool(item.post.message.isCopyProtected())])
    }
    func closeReveal(animated: Bool = true) { view?.closeReveal(animated: animated) }

    func swipe(_ key: Int, _ action: String) {
        guard let item = postItem(key) else { return }
        NewsFeedTrace.log("feedback swipe \(action) key \(key) post \(item.post.identity) reader \(item.isReader)")
        switch action {
        case "displayMode": item.arguments.toggleDisplayMode(item.post)
        case "interesting":
            if item.isReader, item.swipes, item.feedback?.liked != true { burst(key, "interesting") }
            item.perform(.interesting)
        case "swipeNotInterested": item.perform(.notInterested)
        case "notInterested":
            guard item.isReader, item.swipes, !NewsMorphMotion.reducesMotion else {
                item.perform(.notInterested)
                return
            }
            lock.lock()
            let pending = rowState[key]?.burst?.kind == action
            lock.unlock()
            guard !pending else { return }
            burst(key, action)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.readerFeedbackDelay) { item.perform(.notInterested) }
        default: break
        }
    }

    private func changeRow(_ key: Int, _ change: (inout RowEphemeral) -> Void) {
        lock.lock()
        change(&rowState[key, default: RowEphemeral()])
        lock.unlock()
        republish?()
    }

    private func burst(_ key: Int, _ kind: String) {
        changeRow(key) { $0.burst = NewsPostBurst(kind: kind, at: ProcessInfo.processInfo.systemUptime) }
    }

    func showPostMenu(_ key: Int) {
        guard let view, let item = postItem(key) else { return }
        let menu = self.menu(key)
        var options = LoomMenuOptions(event: Platform.current.input.nativeEvent)
        menuShown = true
        options.onClose = { [weak self] in
            self?.menuShown = false
            self?.menuClosedAt = ProcessInfo.processInfo.systemUptime
        }
        if case let .record(fields) = menu, fields["linkTarget"] == nil, item.isReader, item.swipes || item.feedback == nil {
            let reactions = reactionAccess.contextReactions(message: item.post.message, peerId: item.post.peer.id)
            if !reactions.isEmpty, let panel = AppActions.perform(.newsReactionsPanel, item.context, (reactions, { [weak self, weak item] reaction, rect in
                LoomMenuPresenter.closeAll()
                guard let self, let item else { return }
                if item.chosenReactions.contains(reaction) { self.pulseReaction(key, NewsPostReactionChip.id(reaction)) }
                else { self.expectLanding(key, reaction: reaction, from: rect) }
                item.toggleReaction(reaction)
            })) ?? nil {
                options.topPanel = panel
            }
        }
        view.withMenu(options) { _ = view.handle("postMenuShow", [menu]) }
    }

    private func reactionIcons(_ item: NewsPostRowItem) -> [String: String] {
        guard let chips = item.expandedLayout?.reactions?.chips, let view, let files = LoomScreenController.owner(of: view)?.stickerFiles else { return [:] }
        let filesId = ObjectIdentifier(files)
        if reactionIconFiles != filesId {
            reactionIconFiles = filesId
            reactionIconNames.removeAll()
        }
        var icons: [String: String] = [:]
        for chip in chips {
            if let name = reactionIconNames[chip.reaction] {
                icons[chip.id] = name
            } else if let file = reactionAccess.iconFile(chip.reaction, message: item.post.message, engine: item.context.engine) {
                let name = files.register(file) + ":still"
                reactionIconNames[chip.reaction] = name
                icons[chip.id] = name
            }
        }
        return icons
    }

    private func expectLanding(_ key: Int, reaction: MessageReaction.Reaction, from: NSRect?) {
        landings[key] = NewsReactionLandingRequest(chip: NewsPostReactionChip.id(reaction), reaction: reaction, from: from, deadline: ProcessInfo.processInfo.systemUptime + 1.5)
        landingTimer.scheduleIfIdle(after: 1.0 / 60.0)
    }

    private func checkLandings() {
        let now = ProcessInfo.processInfo.systemUptime
        for (key, landing) in landings {
            guard now <= landing.deadline else { landings[key] = nil; continue }
            guard let item = postItem(key), item.expandedLayout?.reactions?.chips.contains(where: { $0.id == landing.chip && $0.chosen }) == true,
                  let view, let window = view.window, let element = element(Self.reactionElementId(key, landing.chip)) else { continue }
            let frame = view.rect(of: element)
            guard frame.width > 0 else { continue }
            landings[key] = nil
            let side = NewsPostReactionsLayout.iconSize
            let icon = NSRect(x: frame.minX + NewsPostReactionsLayout.insetLeading, y: frame.midY - side / 2, width: side, height: side)
            let chip = landing.chip
            let flies = landing.from != nil
            AppActions.perform(.newsReactionEffect, item.context, NewsReactionLanding(window: window, reaction: landing.reaction, icon: view.convert(icon, to: nil), from: landing.from, conceal: { [weak self] hidden in
                self?.conceal(key, chip: chip, hidden)
            }, landed: { [weak self] in
                if flies { self?.pulseReaction(key, chip) }
            }))
        }
        if !landings.isEmpty { landingTimer.scheduleIfIdle(after: 1.0 / 60.0) }
    }

    private func conceal(_ key: Int, chip: String, _ hidden: Bool) {
        if hidden {
            rowState[key, default: RowEphemeral()].concealedReaction = chip
        } else if rowState[key]?.concealedReaction == chip {
            rowState[key]?.concealedReaction = nil
        } else {
            return
        }
        republish?()
    }

    func showFileProgress(_ key: Int, _ index: Int, _ progress: Double?) {
        changeRow(key) { row in
            var files = row.fileProgress ?? [:]
            files[index] = progress
            row.fileProgress = files.isEmpty ? nil : files
        }
    }

    private func toggleFile(_ key: Int, _ index: Int) {
        guard let item = postItem(key) else { return }
        let files = NewsPostFile.items(item.post)
        guard files.indices.contains(index) else { return }
        let file = files[index]
        let context = item.context
        let id = "\(file.message.id.peerId.toInt64())_\(file.message.id.id)_\(file.file.fileId.id)"
        if let running = fileFetches.removeValue(forKey: id) {
            running.dispose()
            messageMediaFileCancelInteractiveFetch(context: context, messageId: file.message.id, file: file.file)
            showFileProgress(key, index, nil)
            NewsFeedTrace.log("file \(id) download cancelled")
            return
        }
        let status = chatMessageFileStatus(context: context, message: file.message, file: file.file)
        _ = (status |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak self] current in
            guard let self else { return }
            if case .Local = current {
                NewsFeedTrace.log("file \(id) open")
                AppActions.perform(.newsQuickLook, context, (file.file, file.message))
                return
            }
            guard self.fileFetches[id] == nil else { return }
            NewsFeedTrace.log("file \(id) download started")
            let fetches = DisposableSet()
            self.fileFetches[id] = fetches
            self.showFileProgress(key, index, 0)
            fetches.add(messageMediaFileInteractiveFetched(context: context, messageId: file.message.id, messageReference: MessageReference(file.message), file: file.file, userInitiated: true).startStandalone())
            fetches.add((status |> deliverOnMainQueue).startStandalone(next: { [weak self] update in
                guard let self, self.fileFetches[id] === fetches else { return }
                switch update {
                case let .Fetching(_, progress): self.showFileProgress(key, index, Double(progress))
                case .Local:
                    self.fileFetches[id] = nil
                    fetches.dispose()
                    self.showFileProgress(key, index, nil)
                    NewsFeedTrace.log("file \(id) downloaded, open")
                    AppActions.perform(.newsQuickLook, context, (file.file, file.message))
                case .Remote, .Paused: break
                }
            }))
        })
    }

    private func pulseReaction(_ key: Int, _ id: String) {
        changeRow(key) { $0.reactionPulse = NewsReactionPulse(id: id, at: ProcessInfo.processInfo.systemUptime) }
    }

    func menuPick(_ key: Int, _ action: String) {
        if action == "showMenu" { showPostMenu(key); return }
        if action.hasPrefix("link:") {
            let target = String(action.dropFirst(5))
            let layout = postItem(key)?.expandedLayout
            if layout?.body?.drawn?.openLink(target) != true { _ = layout?.preview?.drawnPreview?.openLink(target) }
            return
        }
        if action.hasPrefix("preview:") {
            _ = postItem(key)?.expandedLayout?.preview?.drawnPreview?.open(String(action.dropFirst(8)))
            return
        }
        if action.hasPrefix("file:"), let index = Int(action.dropFirst(5)) { toggleFile(key, index); return }
        if NewsPostStars.handles(action) {
            if let item = postItem(key), item.isReader {
                NewsPostStars.perform(action, context: item.context, messageId: item.post.message.id) { [weak self] in
                    self?.pulseReaction(key, NewsPostReactionChip.id(.stars))
                    self?.expectLanding(key, reaction: .stars, from: nil)
                }
            }
            return
        }
        if action.hasPrefix("react:"), let item = postItem(key), item.isReader {
            let id = String(action.dropFirst(6))
            pulseReaction(key, id)
            if let reaction = NewsPostReactionChip.reaction(id), !item.chosenReactions.contains(reaction) {
                expectLanding(key, reaction: reaction, from: nil)
            }
        }
        let anchor: PlatformHost? = action == "shareExternally" ? (view?.interactionView(id: Self.blockElementId(key)) ?? view) : view
        postItem(key)?.performMenu(action, anchor: anchor)
    }

    private func element(_ id: String) -> Element? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        return view.element(id: id, within: scroll)
    }

    func activate(_ key: Int) { (row(forKey: key) as? NewsEmptyRowItem)?.action?() }

    private func restoredRecord(key: Int, panel: NewsPostFeedbackRowItem, width: CGFloat) -> Value {
        guard let post = panel.restoring else {
            rowState[key]?.restoredCache = nil
            return .null
        }
        if let cached = rowState[key]?.restoredCache, cached.item === post, cached.width == width { return cached.value }
        if width > 0 { _ = post.makeSize(width) }
        images.replace(row: key, specs: post.imageSpecs)
        rowState[key, default: RowEphemeral()].galleryImages = post.galleryTileNames
        let value = post.record(key: key, width: width, times: NewsPostRowTimes(), avatar: LoomPeerAvatars.name(post.post.peer.id), state: NewsPostRowState())
        rowState[key, default: RowEphemeral()].restoredCache = (post, width, value)
        return value
    }

    func feedback(_ key: Int, _ action: String) {
        let item = row(forKey: key)
        NewsFeedTrace.log("feedback action \(action) key \(key) panel \(item is NewsPostFeedbackRowItem)")
        (item as? NewsPostFeedbackRowItem)?.perform(action)
    }

    func interest(_ key: Int, _ id: Int32) {
        let origin = tapOrigin(key: key, id: id)
        lock.lock()
        let item = items[key]
        if let origin { rowState[key, default: RowEphemeral()].interestTap = (id, origin) }
        lock.unlock()
        (item as? NewsInterestsRowItem)?.toggle(id)
    }

    private func tapOrigin(key: Int, id: Int32) -> CGPoint? {
        guard let view, let event = Platform.current.input.nativeEvent, event.window === view.window, event.type == .leftMouseUp || event.type == .leftMouseDown,
              let element = element(NewsInterestsRowItem.chipElementId(key: key, id: id)) else { return nil }
        let rect = view.rect(of: element)
        let point = view.convert(event.locationInWindow, from: nil)
        return rect.contains(point) ? CGPoint(x: point.x - rect.minX, y: point.y - rect.minY) : nil
    }

    private static func record(_ key: Int, _ item: NewsRow, width: CGFloat) -> Value {
        if let item = item as? NewsShimmerRowItem {
            return .record(["key": .int(key), "kind": .string("shimmer"), "skeleton": item.metrics.skeleton(width: width, height: item.height)])
        }
        if let item = item as? NewsEmptyRowItem {
            return .record(["key": .int(key), "kind": .string("empty"), "message": .record(item.message), "height": .double(Double(item.height)), "textHeight": .double(Double(item.textHeight))])
        }
        return .record(["key": .int(key), "kind": .string("none")])
    }

    func isMorphing(_ stableId: AnyHashable) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return keys[stableId].flatMap { rowState[$0]?.morphUntil }.map { $0 > ProcessInfo.processInfo.systemUptime } ?? false
    }

    func stickyAvatarRecord(for item: NewsPostRowItem, owner: NewsPostRowItem, x: CGFloat, y: CGFloat) -> Value? {
        guard let itemKey = key(of: item), let ownerKey = key(of: owner) else { return nil }
        lock.lock()
        let morphing = rowState[ownerKey]?.morphUntil.map { $0 > ProcessInfo.processInfo.systemUptime } ?? false
        lock.unlock()
        var fields: [String: Value] = [:]
        fields["key"] = .int(itemKey)
        fields["match"] = .int(ownerKey)
        fields["avatar"] = .string(LoomPeerAvatars.name(item.post.peer.id))
        fields["name"] = .string(item.nameText)
        fields["x"] = .double(Double(x))
        fields["y"] = .double(Double(y))
        fields["morphing"] = .bool(morphing)
        return .record(LoomRecord(fields))
    }

    func key(of item: NewsRow) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return keys[item.stableId]
    }

    func snapshot(band: CGFloat, headers: Bool) -> (records: [Value], retained: [Int: NewsRow], keyMap: [AnyHashable: Int], nextKey: Int)? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        let viewport = view.rect(of: scroll)
        let near = viewport.insetBy(dx: 0, dy: -viewport.height * band)
        lock.lock()
        let published = self.published
        let items = self.items
        let keyMap = self.keys
        let next = nextKey
        lock.unlock()
        var records: [Value] = []
        records.reserveCapacity(published.count)
        var retained: [Int: NewsRow] = [:]
        for record in published {
            guard case let .record(fields) = record, let key = fields["key"]?.asInt, let kind = fields["kind"]?.asString else {
                records.append(record)
                continue
            }
            switch kind {
            case "post":
                let shown = element(Self.elementId(key)).map { near.intersects(view.rect(of: $0)) } ?? false
                if shown, let item = items[key] {
                    records.append(record)
                    retained[key] = item
                } else if headers, let post = items[key] as? NewsPostRowItem {
                    records.append(Self.headerStub(key: key, post: post))
                } else {
                    records.append(Self.stubRecord(key: key, height: CGFloat(fields["height"]?.asDouble ?? 0)))
                }
            case "feedback", "interests":
                records.append(record)
                if let item = items[key] { retained[key] = item }
            default:
                records.append(record)
            }
        }
        return (records, retained, keyMap, next)
    }

    func unload(retaining retained: [Int: NewsRow]) {
        lock.lock()
        items = retained
        rowState = rowState.compactMapValues { entry in entry.fileProgress.map { RowEphemeral(fileProgress: $0) } }
        landings = [:]
        stubbedKeys = []
        lazyKeys = []
        stubSources = [:]
        published = []
        publishedIndex = [:]
        order = []
        avatarPlan = [:]
        evictedCount = 0
        releasedCount = 0
        lock.unlock()
        images.retain(rows: Set(retained.keys), scope: scope)
    }

    func restore(_ snapshot: NewsFeedListSnapshot) {
        let order = snapshot.records.compactMap { record -> Int? in
            guard case let .record(fields) = record else { return nil }
            return fields["key"]?.asInt
        }
        var tiles: [Int: [String]] = [:]
        for (key, item) in snapshot.retained {
            let post = (item as? NewsPostRowItem) ?? (item as? NewsPostFeedbackRowItem)?.restoring
            guard let post, post.hasPayload else { continue }
            images.replace(row: key, specs: post.imageSpecs)
            tiles[key] = post.galleryTileNames
        }
        lock.lock()
        for (key, names) in tiles { rowState[key, default: RowEphemeral()].galleryImages = names }
        for (stableId, key) in snapshot.keyMap where keys[stableId] == nil { keys[stableId] = key }
        nextKey = max(nextKey, snapshot.nextKey)
        for (key, item) in snapshot.retained { items[key] = item }
        storeRecords(order.count == snapshot.records.count ? snapshot.records : [], order: order, reindexes: true)
        lock.unlock()
    }

    func row(forKey key: Int) -> NewsRow? {
        lock.lock()
        defer { lock.unlock() }
        return items[key]
    }

    func rowTop(key: Int) -> CGFloat? {
        guard let view, let scroll = view.scrollElement(id: scrollId), let row = element(Self.elementId(key)) else { return nil }
        return view.rect(of: row).minY - view.rect(of: scroll).minY
    }

    func visible() -> Visible? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        let viewport = view.rect(of: scroll)
        lock.lock()
        let keyed = order.compactMap { key in items[key].map { (key, $0) } }
        lock.unlock()
        var rows: [(item: NewsRow, frame: CGRect)] = []
        for (key, item) in keyed {
            guard let element = element(Self.elementId(key)) else { continue }
            let frame = view.rect(of: element)
            guard frame.intersects(viewport) else { continue }
            if let post = item as? NewsPostRowItem { syncGalleryOffset(post) }
            rows.append((item, frame))
        }
        return Visible(viewport: viewport, rows: rows)
    }

    func syncGalleryOffset(_ item: NewsPostRowItem) {
        guard item.isExpanded, item.galleryOffset != 0, let key = key(of: item), view != nil else {
            if !item.isExpanded { item.galleryOffset = 0 }
            return
        }
        item.galleryOffset = element(Self.galleryElementId(key))?.scrollOffset.x ?? 0
    }

    func scrollToTop() {
        guard let view else { return }
        view.updateNow()
        if let scroll = view.scrollElement(id: scrollId) { view.scroll(scroll, toOffset: 0, animated: false) }
    }

    private func slotContent(_ source: String) -> NewsNativePostContent? {
        let parts = source.split(separator: ":")
        guard parts.count == 2, parts[0] == "news-body", let key = Int(parts[1]),
              let item = postItem(key), let layout = item.expandedLayout else { return nil }
        return layout.body
    }

    func openLink(atWindowPoint point: NSPoint, in window: Window) -> Bool {
        slots.allObjects.contains { $0.openLink(atWindowPoint: point, in: window) }
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, changed in
            guard let self else { return nil }
            let source = element.style.image
            if source.hasPrefix("peerStatus:") || source.hasPrefix("emoji:") || source.hasPrefix(LoomStickerFiles.prefix) || source.hasPrefix("lottie:") {
                return self.accountMedia?(element, changed).map(NewsFollowingControl.init)
            }
            guard let content = self.slotContent(source), let makeView = content.makeView else { return nil }
            let control = NewsPostSlotControl(content, makeView: makeView)
            self.slots.add(control)
            return control
        }
    }

    private func galleryProxy(key: Int, index: Int) -> LoomHost? {
        guard let view, view.window != nil, let tile = element(Self.tileElementId(key, index)) else { return nil }
        if let gallery = element(Self.galleryElementId(key)) {
            let viewport = view.rect(of: gallery)
            let frame = view.rect(of: tile)
            if frame.minX < viewport.minX { view.scroll(gallery, byX: frame.minX - viewport.minX) }
            else if frame.maxX > viewport.maxX { view.scroll(gallery, byX: frame.maxX - viewport.maxX) }
        }
        return view.interactionView(id: Self.tileElementId(key, index))
    }

    func allowsReveal() -> Bool {
        guard let view, let window = view.window else { return true }
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        if rowState.values.contains(where: { ($0.morphUntil ?? 0) > now }) {
            lock.unlock()
            return false
        }
        let galleries = rowState.compactMap { $0.value.galleryImages?.isEmpty == false ? $0.key : nil }
        let layout = items.values.lazy.compactMap { ($0 as? NewsPostRowItem)?.context.layout }.first
        lock.unlock()
        if layout == .minimisize { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return !galleries.contains { key in
            guard let gallery = element(Self.galleryElementId(key)), gallery.contentSize.width > gallery.frame.width + 1 else { return false }
            return view.rect(of: gallery).contains(point)
        }
    }

    private func attachScrollObserver() {
        guard scrollObserver == nil, scrolled != nil, let view else { return }
        scrollObserver = view.addScrollObserver(strips: true) { [weak self] element in
            guard let self else { return }
            let id = element.style.id
            if id.hasPrefix("news_gallery_"), let key = Int(id.dropFirst(13)), let item = self.postItem(key) {
                item.galleryOffset = element.scrollOffset.x
                item.arguments.recordReadActivity()
                self.galleryMoved?()
            } else if id == self.scrollId {
                self.scrolled?()
            }
        }
    }
}

final class NewsFollowingControl: LoomHostProvider {
    private let control: LoomNativeControl
    var nativeHost: LoomHost { control.view }
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }

    init(_ control: LoomNativeControl) { self.control = control }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let layer = control.view.layer
        let followed = layer?.opacity
        control.update(element, theme: theme, animated: animated)
        if let layer, let followed, layer.opacity != followed {
            withoutLayerActions { layer.opacity = followed }
        }
    }

    func frame(for rect: CGRect) -> CGRect { control.frame(for: rect) }
}
