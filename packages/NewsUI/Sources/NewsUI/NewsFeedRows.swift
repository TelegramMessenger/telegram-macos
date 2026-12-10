import Cocoa
import AvatarUI
import InputDataUI
import TelegramUtils
import TelegramContext
import LoomCore
import Postbox
import ShortPeerRow
import TelegramCore
import TelegramTheme
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramMediaUtils

final class NewsFeedRows {
    struct Visible {
        let viewport: CGRect
        let rows: [(item: NewsRow, frame: CGRect)]
    }

    struct SlotContent {
        let content: NewsNativePostContent?
        let recommendation: EngineFeedRecommendation?
        let surface: EngineFeedSurface
    }

    static let keyStride = 1 << 24

    static func scope(of key: Int) -> Int {
        key / keyStride
    }

    let scope: Int
    let scrollId: String

    init(scope: Int = 0, scrollId: String = "feed0", keyOffset: Int = 0) {
        self.scope = scope
        self.scrollId = scrollId
        nextKey = scope * NewsFeedRows.keyStride + keyOffset
    }

    var animatesMorph: () -> Bool = { true }
    var defersOffscreenWidth = false
    var quietRows = Set<AnyHashable>()

    private static let measuredViewportMargin: CGFloat = 200

    private func viewportBand() -> Range<CGFloat>? {
        guard let view, let scroll = view.scrollElement(id: scrollId), scroll.frame.height > 0 else { return nil }
        let top = scroll.scrollOffset.y - scroll.contentInsetTop - NewsFeedRows.measuredViewportMargin
        return top ..< top + scroll.frame.height + NewsFeedRows.measuredViewportMargin * 2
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

    weak var view: LoomView? {
        didSet {
            guard oldValue !== view else { return }
            if let id = scrollObserver { oldValue?.removeScrollObserver(id) }
            scrollObserver = nil
            attachScrollObserver()
            registerKnownReactionIcons()
        }
    }

    private func registerKnownReactionIcons() {
        guard let view, let files = LoomScreenController.owner(of: view)?.stickerFiles else { return }
        for file in NewsReactionAccessCache.iconFiles.values {
            files.register(file)
        }
    }
    var scrolled: (() -> Void)? {
        didSet { attachScrollObserver() }
    }

    private var keys: [AnyHashable: Int] = [:]
    private var nextKey = 0
    private var order: [Int] = []
    private var items: [Int: NewsRow] = [:]
    private var feedbackTimes: [Int: NewsFeedbackTimes] = [:]
    private var interestToggles: [Int: [Int32: NewsInterestToggle]] = [:]
    private var interestTaps: [Int: (id: Int32, origin: CGPoint)] = [:]
    private var postTimes: [Int: NewsPostRowTimes] = [:]
    private var morphUntil: [Int: Double] = [:]
    private(set) var modeSwitches = 0
    private(set) var recordsBuilt = 0
    private var heightChanged = false

    func takeHeightChange() -> Bool {
        let changed = heightChanged
        heightChanged = false
        return changed
    }

    func beginModeSwitch() {
        lock.lock()
        modeSwitches += 1
        freshTimes.removeAll()
        lock.unlock()
    }
    private var freshTimes: [Int: NewsPostFresh] = [:]
    private var burstTimes: [Int: NewsPostBurst] = [:]
    private var reactionPulses: [Int: NewsReactionPulse] = [:]
    private var fileProgress: [Int: [Int: Double]] = [:]
    private var fileFetches: [String: DisposableSet] = [:]
    private var concealedReactions: [Int: String] = [:]
    private var landings: [Int: NewsReactionLandingRequest] = [:]
    private var landingScheduled = false
    private var menuShown = false
    private var menuClosedAt: CFTimeInterval = 0
    static let menuDismissGrace: CFTimeInterval = 0.4

    var suppressesOpenAfterMenu: Bool {
        menuShown || CACurrentMediaTime() - menuClosedAt < NewsFeedRows.menuDismissGrace
    }
    private lazy var reactionAccess: NewsReactionAccessCache = {
        let cache = NewsReactionAccessCache()
        cache.loaded = { [weak self] in
            DispatchQueue.main.async { self?.republish?() }
        }
        return cache
    }()
    private var cascadeTimes: [Int: NewsPostCascade] = [:]
    private var galleryImages: [Int: [String]] = [:]
    private(set) var avatars: LoomPeerAvatars?
    private(set) var images = NewsRowImages(fallback: nil)

    func share(avatars: LoomPeerAvatars?, images: NewsRowImages) {
        self.avatars = avatars
        self.images = images
        lock.lock()
        postCache = [:]
        lock.unlock()
    }
    var republish: (() -> Void)?
    var galleryMoved: (() -> Void)?
    var avatarPlan: [AnyHashable: NewsStickyAvatars.RowAvatar] = [:]
    private var scrollObserver: Int?
    private let lock = NSLock()

    deinit {
        if let id = scrollObserver { view?.removeScrollObserver(id) }
    }

    static let avatarFont: (CGSize) -> NSFont = { size in
        .avatar(size.width <= NewsPostRowItem.avatarSize ? 8 : size.width >= 36 ? 16 : 9)
    }

    private static let cascadeLifetime: Double = 1.2

    static func heightHint(_ row: Value) -> CGFloat? {
        guard case let .record(record) = row, let kind = record["kind"]?.asString, kind == "post" || kind == "stub", let height = record["height"]?.asDouble else { return nil }
        return CGFloat(height)
    }

    static func headerStub(key: Int, post: NewsPostRowItem, selection: Bool = true) -> Value {
        let status = post.statusPresentation(selected: selection && post.usesSelectedForeground)
        return .record(LoomRecord([
            "key": .int(key),
            "kind": .string("stub"),
            "height": .double(Double(post.height)),
            "identity": .string(post.post.identity),
            "avatar": .string(LoomPeerAvatars.name(post.post.peer.id)),
            "name": .string(post.nameText.string),
            "time": .string(post.timeText.string),
            "date": .int(Int(post.post.message.timestamp)),
            "status": .string(status?.source ?? ""),
            "statusIcon": .string(status?.icon ?? ""),
            "statusW": .double(Double(status?.size.width ?? 0)),
            "statusH": .double(Double(status?.size.height ?? 0)),
            "selected": .bool(selection && post.isActive),
            "active": .bool(selection && post.usesSelectedForeground),
        ]))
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
            let key: Int
            if let existing = keys[post.stableId] {
                key = existing
            } else {
                nextKey += 1
                key = nextKey
                keys[post.stableId] = key
            }
            if post.hasPayload {
                releasedCount += 1
                post.releasePayload()
            }
            items[key] = post
            postCache[key] = nil
            lazyKeys.remove(key)
            stubbedKeys.insert(key)
            stubSources[key] = StubSource(post: post, replaced: false, times: postTimes[key] ?? NewsPostRowTimes(), state: nil, rowWidth: post.width)
            peers.append(post.post.peer)
            return (key, NewsFeedRows.headerStub(key: key, post: post, selection: false))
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
                if let item = items[key], keys[item.stableId] == key {
                    keys[item.stableId] = nil
                }
                items[key] = nil
                stubbedKeys.remove(key)
                stubSources[key] = nil
                lazyKeys.remove(key)
                feedbackTimes[key] = nil
                interestToggles[key] = nil
                interestTaps[key] = nil
                postTimes[key] = nil
                morphUntil[key] = nil
                freshTimes[key] = nil
                cascadeTimes[key] = nil
                concealedReactions[key] = nil
                galleryImages[key] = nil
                postCache[key] = nil
            }
        }
        published = records
        if !removed.isEmpty || !inserted.isEmpty || keyOrder != order {
            publishedIndex = Dictionary(keyOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        order = keyOrder
        let liveRows = removed.isEmpty ? nil : Set(keyOrder).subtracting(stubbedKeys)
        lock.unlock()
        if let liveRows {
            images.retain(rows: liveRows, scope: scope)
        }
        if !peers.isEmpty {
            avatars?.update(peers)
        }
        return records
    }

    private func keptHeaderStub(key: Int, post: NewsPostRowItem) -> Value? {
        guard stubbedKeys.contains(key), let index = publishedIndex[key], index < published.count,
              case let .record(fields) = published[index], fields["kind"]?.asString == "stub", fields["identity"] != nil,
              fields["height"]?.asDouble == Double(post.height), fields["selected"]?.isTruthy == (!dropsAll && post.isActive),
              fields["active"]?.isTruthy == (!dropsAll && post.usesSelectedForeground), fields["time"]?.asString == post.timeText.string else { return nil }
        return published[index]
    }

    static func stubRecord(key: Int, height: CGFloat) -> Value {
        .record(LoomRecord(["key": .int(key), "kind": .string("stub"), "height": .double(Double(height))]))
    }

    private static func deferredStub(key: Int, post: NewsPostRowItem) -> Value {
        headerStub(key: key, post: post)
    }

    private struct StubSource {
        let post: NewsPostRowItem
        let replaced: Bool
        let times: NewsPostRowTimes
        let state: NewsPostRowState?
        let rowWidth: CGFloat
    }

    static let recordBudget: CFTimeInterval = 0.004
    var eagerBudget: CFTimeInterval = NewsFeedRows.recordBudget
    var buildRange: Range<CGFloat>?
    var keepRange: Range<CGFloat>?
    var preparedRange: (range: Range<CGFloat>, until: CFTimeInterval)?
    var headKeep: CGFloat = 0
    var dropsAll = false
    var viewportRange: Range<CGFloat>?
    private(set) var evictedCount = 0
    private(set) var releasedCount = 0
    var leadsDown = true
    private(set) var stubbedKeys = Set<Int>()
    private(set) var lazyKeys = Set<Int>()
    private var stubSources: [Int: StubSource] = [:]
    private var published: [Value] = []
    private var publishedIndex: [Int: Int] = [:]

    private func buildPostRecord(key: Int, source: StubSource, theme currentTheme: ObjectIdentifier, changed: inout Set<String>) -> Value {
        let post = source.post
        let heightBefore = post.height
        if source.rowWidth > 0 {
            _ = post.makeSize(source.rowWidth)
        }
        let specs = post.imageSpecs
        images.replace(row: key, specs: specs)
        galleryImages[key] = post.galleryTileNames
        let state = source.state ?? deferredState(key: key, post: post)
        let value = post.record(key: key, width: source.rowWidth, times: source.times, avatar: LoomPeerAvatars.name(post.post.peer.id), state: state)
        recordsBuilt += 1
        if post.height != heightBefore {
            heightChanged = true
            newsJumpNote("\(scrollId) record height \(post.post.identity) \(Int(heightBefore))->\(Int(post.height))")
        }
        postCache[key] = PostCacheEntry(item: post, width: source.rowWidth, time: post.timeText.string, times: source.times, state: state, theme: currentTheme, value: value)
        if source.replaced, post.isExpanded {
            changed.insert("news-body:\(key)")
            changed.insert("news-preview:\(key)")
        }
        stubbedKeys.remove(key)
        stubSources[key] = nil
        return value
    }

    private static func payloadWidth(_ source: StubSource) -> CGFloat {
        source.rowWidth > 0 ? source.rowWidth : (source.post.payloadWidth ?? source.post.width)
    }

    private func buildPayloadOnMain(_ post: NewsPostRowItem, width: CGFloat, reason: String) {
        let started = CACurrentMediaTime()
        let heightBefore = post.height
        post.attachPayload(post.makePayload(width: width))
        if post.height != heightBefore {
            heightChanged = true
            newsJumpNote("\(scrollId) payload main height \(post.post.identity) \(Int(heightBefore))->\(Int(post.height))")
        }
        NewsFeedTrace.log(String(format: "payload main %@ %.2f ms %@", post.post.identity, (CACurrentMediaTime() - started) * 1000, reason))
    }

    private func isOutsideKeep(top: CGFloat, height: CGFloat) -> Bool {
        guard let keep = keepRange, top >= headKeep else { return false }
        if let prepared = preparedRange, CACurrentMediaTime() < prepared.until, top + height > prepared.range.lowerBound, top < prepared.range.upperBound {
            return false
        }
        return top + height < keep.lowerBound || top > keep.upperBound
    }

    private func isVisible(top: CGFloat, height: CGFloat) -> Bool {
        guard let viewport = viewportRange else { return false }
        return top < viewport.upperBound && top + height > viewport.lowerBound
    }

    func payloadJobs(_ candidates: [NewsRow]) -> [NewsPayloadPrefetcher.Job] {
        lock.lock()
        defer { lock.unlock() }
        var jobs: [NewsPayloadPrefetcher.Job] = []
        jobs.reserveCapacity(candidates.count)
        for row in candidates {
            guard let key = keys[row.stableId], stubbedKeys.contains(key), let source = stubSources[key], source.post === row, !source.post.hasPayload else { continue }
            jobs.append(NewsPayloadPrefetcher.Job(key: key, item: source.post, width: NewsFeedRows.payloadWidth(source)))
        }
        return jobs
    }

    func awaitsPayload(_ job: NewsPayloadPrefetcher.Job) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard stubbedKeys.contains(job.key), let source = stubSources[job.key], source.post === job.item, !job.item.hasPayload else { return false }
        return NewsFeedRows.payloadWidth(source) == job.width
    }

    func attachPayloadsOnMain(_ keys: [Int], reason: String) {
        lock.lock()
        let jobs: [(post: NewsPostRowItem, width: CGFloat)] = keys.compactMap { key in
            guard stubbedKeys.contains(key), let source = stubSources[key], !source.post.hasPayload else { return nil }
            return (source.post, NewsFeedRows.payloadWidth(source))
        }
        lock.unlock()
        for job in jobs {
            buildPayloadOnMain(job.post, width: job.width, reason: reason)
        }
    }

    private var refreshes = 0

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
            guard let key = keys[id], morphUntil[key] == nil, let post = items[key] as? NewsPostRowItem, !stubbedKeys.contains(key) else { continue }
            postCache[key] = nil
            galleryImages[key] = nil
            lazyKeys.remove(key)
            stubbedKeys.insert(key)
            stubSources[key] = StubSource(post: post, replaced: false, times: postTimes[key] ?? NewsPostRowTimes(), state: nil, rowWidth: post.width)
            if post.hasPayload {
                releasedCount += 1
                post.releasePayload()
            }
            evictedCount += 1
            if let index = publishedIndex[key], index < published.count {
                published[index] = NewsFeedRows.headerStub(key: key, post: post)
                dropped += 1
            }
        }
        let result = dropped > 0 ? published : nil
        let kept = Set(order).subtracting(stubbedKeys)
        lock.unlock()
        if result != nil {
            images.retain(rows: kept, scope: scope)
        }
        return result
    }

    func refreshAvatars(_ stableIds: Set<AnyHashable>) -> [Value]? {
        guard !stableIds.isEmpty else { return nil }
        let currentTheme = ObjectIdentifier(theme)
        var changed = Set<String>()
        var nextRelease: Double?
        var refreshed = 0
        lock.lock()
        let now = CACurrentMediaTime()
        for id in stableIds {
            guard let key = keys[id], !stubbedKeys.contains(key), let post = items[key] as? NewsPostRowItem, post.hasPayload,
                  let index = publishedIndex[key], index < published.count else { continue }
            lazyKeys.remove(key)
            let cascade = expiring(&cascadeTimes, key: key, now: now, until: { $0.at + $0.delay + NewsFeedRows.cascadeLifetime }, nextRelease: &nextRelease)
            let state = postState(key: key, post: post, now: now, cascade: cascade, firstTileVisible: true, nextRelease: &nextRelease)
            let times = postTimes[key] ?? NewsPostRowTimes()
            let width = postCache[key]?.width ?? post.width
            if let cached = postCache[key], cached.item === post, cached.width == width, cached.times == times, cached.state == state, cached.theme == currentTheme {
                continue
            }
            published[index] = buildPostRecord(key: key, source: StubSource(post: post, replaced: false, times: times, state: state, rowWidth: width), theme: currentTheme, changed: &changed)
            refreshed += 1
        }
        let result = refreshed > 0 ? published : nil
        lock.unlock()
        if !changed.isEmpty { view?.invalidateMedia { changed.contains($0) } }
        if let nextRelease {
            scheduleRelease(at: nextRelease)
        }
        return result
    }

    func fill(priority: [Int], budget: CFTimeInterval) -> [Value]? {
        let started = CACurrentMediaTime()
        let currentTheme = ObjectIdentifier(theme)
        var changed = Set<String>()
        var filled = 0
        var processed = 0
        var nextRelease: Double?
        lock.lock()
        for key in priority {
            if processed > 0, CACurrentMediaTime() - started >= budget {
                break
            }
            if stubbedKeys.contains(key) {
                guard let source = stubSources[key], source.post.hasPayload, let index = publishedIndex[key], index < published.count else { continue }
                published[index] = buildPostRecord(key: key, source: source, theme: currentTheme, changed: &changed)
                filled += 1
                processed += 1
            } else if lazyKeys.remove(key) != nil, let post = items[key] as? NewsPostRowItem, let index = publishedIndex[key], index < published.count {
                processed += 1
                let now = CACurrentMediaTime()
                let cascade = expiring(&cascadeTimes, key: key, now: now, until: { $0.at + $0.delay + NewsFeedRows.cascadeLifetime }, nextRelease: &nextRelease)
                let state = postState(key: key, post: post, now: now, cascade: cascade, firstTileVisible: true, nextRelease: &nextRelease)
                let times = postTimes[key] ?? NewsPostRowTimes()
                let width = postCache[key]?.width ?? post.width
                if let cached = postCache[key], cached.item === post, cached.width == width, cached.time == post.timeText.string, cached.times == times, cached.state == state, cached.theme == currentTheme {
                    continue
                }
                published[index] = buildPostRecord(key: key, source: StubSource(post: post, replaced: false, times: times, state: state, rowWidth: width), theme: currentTheme, changed: &changed)
                filled += 1
            }
        }
        let result = filled > 0 ? published : nil
        lock.unlock()
        if !changed.isEmpty { view?.invalidateMedia { changed.contains($0) } }
        if let nextRelease {
            scheduleRelease(at: nextRelease)
        }
        return result
    }

    private static let elementPrefix = "news_row_"

    static func elementId(_ key: Int) -> String {
        "\(elementPrefix)\(key)"
    }

    static func rowKey(elementId id: String) -> Int? {
        guard id.hasPrefix(elementPrefix) else { return nil }
        return Int(id.dropFirst(elementPrefix.count))
    }

    static func peerDropTarget(in view: LoomView, atWindowPoint point: NSPoint, rows: (Int) -> NewsFeedRows?) -> PeerDropTarget? {
        let local = view.convert(point, from: nil)
        guard view.bounds.contains(local),
              let row = view.deepestElement(at: local, where: { rowKey(elementId: $0.style.id) != nil }),
              let key = rowKey(elementId: row.style.id), let item = rows(key)?.postItem(key) else { return nil }
        let visible = view.convert(view.visibleRect, to: nil)
        let rect = view.convert(view.rect(of: row), to: nil).intersection(visible)
        guard !rect.isEmpty else { return nil }
        return PeerDropTarget(item: .message(item.post.message, chat: item.post.peer), rect: rect)
    }

    static func blockElementId(_ key: Int) -> String {
        "news_post_block_\(key)"
    }

    static func galleryElementId(_ key: Int) -> String {
        "news_gallery_\(key)"
    }

    static func tileElementId(_ key: Int, _ index: Int) -> String {
        "news_tile_\(key)_\(index)"
    }

    private struct PostCacheEntry {
        let item: NewsPostRowItem
        let width: CGFloat
        let time: String
        let times: NewsPostRowTimes
        let state: NewsPostRowState
        let theme: ObjectIdentifier
        let value: Value
    }

    private var postCache: [Int: PostCacheEntry] = [:]

    private func expiring<T>(_ moments: inout [Int: T], key: Int, now: Double, until: (T) -> Double, nextRelease: inout Double?) -> T? {
        guard let moment = moments[key] else { return nil }
        let end = until(moment)
        if end <= now {
            moments[key] = nil
            return nil
        }
        nextRelease = min(nextRelease ?? end, end)
        return moment
    }

    @discardableResult
    func update(_ list: [NewsRow], width: CGFloat) -> [Value] {
        var ids: [Value] = []
        var changed = Set<String>()
        var live = Set<Int>()
        var order: [Int] = []
        var feedbackPeers: [Peer] = []
        var postPeers: [Peer] = []
        let now = CACurrentMediaTime()
        var nextRelease: Double?
        var startedMorph = false
        let currentTheme = ObjectIdentifier(theme)
        let band = defersOffscreenWidth ? viewportBand() : nil
        var evicted = Set<Int>()
        var released = 0
        var deferredPosts: [(index: Int, key: Int, source: StubSource, distance: CGFloat)] = []
        var rowTop: CGFloat = 0
        lock.lock()
        var previousReaderPosts = Set<String>()
        var previousReaderPanels: [String: Bool] = [:]
        for item in items.values {
            if let post = item as? NewsPostRowItem, post.isReader {
                previousReaderPosts.insert(post.post.identity)
            } else if let panel = item as? NewsPostFeedbackRowItem, panel.isReader {
                previousReaderPanels[panel.post.identity] = panel.isDone
            }
        }
        var swapsPanel = false
        var remainingPanels = Set(previousReaderPanels.keys)
        for item in list {
            if let panel = item as? NewsPostFeedbackRowItem, panel.isReader {
                remainingPanels.remove(panel.post.identity)
                if previousReaderPosts.contains(panel.post.identity) || (panel.isDone && previousReaderPanels[panel.post.identity] == false) {
                    swapsPanel = true
                }
            } else if let post = item as? NewsPostRowItem, post.isReader, previousReaderPanels[post.post.identity] != nil {
                remainingPanels.remove(post.post.identity)
                swapsPanel = true
            }
            let itemTop = rowTop
            rowTop += item.height
            let keepsWidth = band.map { itemTop >= $0.upperBound || itemTop + item.height <= $0.lowerBound } ?? false
            let rowWidth = keepsWidth && item.isMeasured ? item.width : width
            let key: Int
            if let existing = keys[item.stableId] {
                key = existing
            } else {
                nextKey += 1
                key = nextKey
                keys[item.stableId] = key
            }
            live.insert(key)
            order.append(key)
            let cascade = expiring(&cascadeTimes, key: key, now: now, until: { $0.at + $0.delay + NewsFeedRows.cascadeLifetime }, nextRelease: &nextRelease)
            if let feedback = item as? NewsPostFeedbackRowItem {
                var times = feedbackTimes[key] ?? NewsFeedbackTimes()
                if let previous = items[key] as? NewsPostFeedbackRowItem, previous !== feedback {
                    times.advance(from: previous, to: feedback, now: CACurrentMediaTime())
                }
                feedbackTimes[key] = times
                feedbackPeers.append(feedback.post.peer)
                ids.append(feedback.record(key: key, times: times, avatar: LoomPeerAvatars.name(feedback.post.peer.id), cascade: NewsRowCascade.value(cascade), restored: restoredRecord(key: key, panel: feedback, width: rowWidth)))
            } else if let post = item as? NewsPostRowItem {
                let previous = items[key] as? NewsPostRowItem
                if morphUntil[key] == nil, dropsAll || isOutsideKeep(top: itemTop, height: item.height) {
                    if previous === post, !post.hasPayload, let kept = keptHeaderStub(key: key, post: post) {
                        ids.append(kept)
                        postPeers.append(post.post.peer)
                        evicted.insert(key)
                        continue
                    }
                    ids.append(NewsFeedRows.headerStub(key: key, post: post, selection: !dropsAll))
                    postPeers.append(post.post.peer)
                    evicted.insert(key)
                    postCache[key] = nil
                    galleryImages[key] = nil
                    lazyKeys.remove(key)
                    stubbedKeys.insert(key)
                    stubSources[key] = StubSource(post: post, replaced: previous.map { $0 !== post } ?? false, times: postTimes[key] ?? NewsPostRowTimes(), state: nil, rowWidth: rowWidth)
                    if post.hasPayload {
                        released += 1
                        post.releasePayload()
                    }
                    items[key] = item
                    continue
                }
                if previous === post, morphUntil[key] == nil, let range = buildRange, itemTop + item.height < range.lowerBound || itemTop > range.upperBound,
                   let cached = postCache[key], cached.item === post, cached.width == rowWidth, cached.theme == currentTheme {
                    ids.append(cached.value)
                    lazyKeys.insert(key)
                    postPeers.append(post.post.peer)
                    items[key] = item
                    continue
                }
                lazyKeys.remove(key)
                var firstTileVisible = true
                let expandsReaderText = post.isReader && previous?.isReader == true && previous?.post.isTextExpanded != post.post.isTextExpanded
                if let previous, previous !== post, post.post.animatesPresentation || expandsReaderText, !NewsMorphMotion.reducesMotion,
                   previous.post.displayMode != post.post.displayMode || previous.post.isTextExpanded != post.post.isTextExpanded {
                    morphUntil[key] = now + NewsMorphMotion.duration + 0.1
                    startedMorph = true
                    if previous.isExpanded {
                        firstTileVisible = (element(NewsFeedRows.galleryElementId(key))?.scrollOffset.x ?? previous.galleryOffset) < 1
                    }
                }
                if let previous, previous !== post, (morphUntil[key] ?? 0) <= now {
                    post.galleryOffset = previous.galleryOffset
                }
                var times = postTimes[key] ?? NewsPostRowTimes()
                if let previous, previous !== post {
                    times.advance(from: previous, to: post, now: now)
                }
                postTimes[key] = times
                if let range = buildRange, itemTop + item.height < range.lowerBound || itemTop > range.upperBound, postCache[key]?.item !== post {
                    let below = itemTop > range.upperBound
                    let gap = below ? itemTop - range.upperBound : range.lowerBound - (itemTop + item.height)
                    let distance = below == leadsDown ? gap : gap * 4
                    deferredPosts.append((ids.count, key, StubSource(post: post, replaced: previous.map { $0 !== post } ?? false, times: times, state: nil, rowWidth: rowWidth), distance))
                    ids.append(NewsFeedRows.deferredStub(key: key, post: post))
                    postPeers.append(post.post.peer)
                    items[key] = item
                    continue
                }
                let state = postState(key: key, post: post, now: now, cascade: cascade, firstTileVisible: firstTileVisible, nextRelease: &nextRelease)
                if let cached = postCache[key], cached.item === post, cached.width == rowWidth, cached.time == post.timeText.string, cached.times == times, cached.state == state, cached.theme == currentTheme {
                    ids.append(cached.value)
                    stubbedKeys.remove(key)
                    stubSources[key] = nil
                } else if let range = buildRange, itemTop + item.height < range.lowerBound || itemTop > range.upperBound {
                    let below = itemTop > range.upperBound
                    let gap = below ? itemTop - range.upperBound : range.lowerBound - (itemTop + item.height)
                    let distance = below == leadsDown ? gap : gap * 4
                    deferredPosts.append((ids.count, key, StubSource(post: post, replaced: previous.map { $0 !== post } ?? false, times: times, state: state, rowWidth: rowWidth), distance))
                    ids.append(NewsFeedRows.deferredStub(key: key, post: post))
                } else if !post.hasPayload, !isVisible(top: itemTop, height: item.height) {
                    deferredPosts.append((ids.count, key, StubSource(post: post, replaced: previous.map { $0 !== post } ?? false, times: times, state: nil, rowWidth: rowWidth), 0))
                    ids.append(NewsFeedRows.deferredStub(key: key, post: post))
                } else {
                    var builtState = state
                    if !post.hasPayload {
                        buildPayloadOnMain(post, width: rowWidth > 0 ? rowWidth : (post.payloadWidth ?? post.width), reason: "update")
                        builtState = postState(key: key, post: post, now: now, cascade: cascade, firstTileVisible: firstTileVisible, nextRelease: &nextRelease)
                    }
                    ids.append(buildPostRecord(key: key, source: StubSource(post: post, replaced: previous.map { $0 !== post } ?? false, times: times, state: builtState, rowWidth: rowWidth), theme: currentTheme, changed: &changed))
                }
                postPeers.append(post.post.peer)
            } else if let interests = item as? NewsInterestsRowItem {
                var toggles = interestToggles[key] ?? [:]
                if let previous = items[key] as? NewsInterestsRowItem, previous !== interests {
                    toggles.merge(interests.toggles(from: previous, now: CACurrentMediaTime(), tap: interestTaps.removeValue(forKey: key))) { $1 }
                }
                interestToggles[key] = toggles
                ids.append(interests.record(key: key, width: rowWidth, toggles: toggles, cascade: NewsRowCascade.value(cascade)))
            } else {
                ids.append(NewsFeedRows.record(key, item, width: rowWidth))
            }
            items[key] = item
        }
        for (stableId, key) in keys where !live.contains(key) {
            keys[stableId] = nil
            items[key] = nil
            feedbackTimes[key] = nil
            interestToggles[key] = nil
            interestTaps[key] = nil
            postTimes[key] = nil
            morphUntil[key] = nil
            freshTimes[key] = nil
            cascadeTimes[key] = nil
            concealedReactions[key] = nil
            galleryImages[key] = nil
            postCache[key] = nil
        }
        deferredPosts.sort { $0.distance < $1.distance }
        var builtDeferred = false
        for deferred in deferredPosts {
            if deferred.source.post.hasPayload, !builtDeferred || CACurrentMediaTime() - now < eagerBudget {
                ids[deferred.index] = buildPostRecord(key: deferred.key, source: deferred.source, theme: currentTheme, changed: &changed)
                builtDeferred = true
            } else {
                stubbedKeys.insert(deferred.key)
                stubSources[deferred.key] = deferred.source
            }
        }
        stubbedKeys.formIntersection(live)
        lazyKeys.formIntersection(live)
        evictedCount = evicted.count
        releasedCount = released
        if stubSources.keys.contains(where: { !stubbedKeys.contains($0) }) {
            stubSources = stubSources.filter { stubbedKeys.contains($0.key) }
        }
        published = ids
        if order != self.order || publishedIndex.count != order.count {
            publishedIndex = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        self.order = order
        lock.unlock()
        images.retain(rows: live.subtracting(evicted), scope: scope)
        if !feedbackPeers.isEmpty || !postPeers.isEmpty { avatars?.update(feedbackPeers + postPeers) }
        if !changed.isEmpty { view?.invalidateMedia { changed.contains($0) } }
        if let nextRelease {
            scheduleRelease(at: nextRelease)
        }
        if startedMorph, animatesMorph() {
            view?.runtime.animateNextFlush(NewsMorphMotion.duration, curve: NewsMorphMotion.curve)
        } else if swapsPanel || !remainingPanels.isEmpty, !NewsMorphMotion.reducesMotion {
            view?.runtime.animateNextFlush(NewsMorphMotion.panelDuration, curve: NewsMorphMotion.panelCurve)
        }
        return ids
    }

    private func deferredState(key: Int, post: NewsPostRowItem) -> NewsPostRowState {
        let now = CACurrentMediaTime()
        var nextRelease: Double?
        let cascade = expiring(&cascadeTimes, key: key, now: now, until: { $0.at + $0.delay + NewsFeedRows.cascadeLifetime }, nextRelease: &nextRelease)
        let state = postState(key: key, post: post, now: now, cascade: cascade, firstTileVisible: true, nextRelease: &nextRelease)
        if let nextRelease {
            DispatchQueue.main.async { [weak self] in
                self?.scheduleRelease(at: nextRelease)
            }
        }
        return state
    }

    private func postState(key: Int, post: NewsPostRowItem, now: Double, cascade: NewsPostCascade?, firstTileVisible: Bool, nextRelease: inout Double?) -> NewsPostRowState {
        if let until = morphUntil[key] {
            if until <= now {
                morphUntil[key] = nil
            } else {
                nextRelease = min(nextRelease ?? until, until)
            }
        }
        let fresh = expiring(&freshTimes, key: key, now: now, until: { $0.at + ($0.landing ? NewsPostRowItem.landingDuration : $0.delay + NewsPostRowItem.freshDuration) }, nextRelease: &nextRelease)
        var state = NewsPostRowState()
        state.burst = expiring(&burstTimes, key: key, now: now, until: { $0.at + NewsPostBurst.duration }, nextRelease: &nextRelease)
        state.reactionPulse = expiring(&reactionPulses, key: key, now: now, until: { $0.at + NewsReactionPulse.duration }, nextRelease: &nextRelease)
        state.concealedReaction = concealedReactions[key]
        state.files = fileProgress[key] ?? [:]
        if post.isReader, post.expandedLayout?.reactions != nil || post.post.message.attributes.contains(where: { $0 is ReactionsMessageAttribute }) {
            state.reactions = reactionAccess.access(engine: post.context.engine, peerId: post.post.peer.id)
            state.reactionIcons = reactionIcons(post)
        }
        state.morphing = morphUntil[key] != nil
        state.switches = modeSwitches
        state.firstTileVisible = firstTileVisible
        state.fresh = fresh
        state.cascade = cascade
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
                freshTimes[key] = NewsPostFresh(at: now, delay: delay + Double(position) * stagger, first: index == 0, last: index == run.count - 1, landing: landing)
                position += 1
            }
        }
        lock.unlock()
    }

    func markCascade(_ list: [NewsRow], now: Double, stagger: Double, maxIndex: Int) {
        lock.lock()
        for (index, item) in list.enumerated() {
            guard let key = keys[item.stableId] else { continue }
            cascadeTimes[key] = NewsPostCascade(at: now, delay: Double(min(index, maxIndex)) * stagger)
        }
        lock.unlock()
    }

    private var releaseAt: Double?

    private func scheduleRelease(at time: Double) {
        if let releaseAt, releaseAt <= time, releaseAt > CACurrentMediaTime() { return }
        releaseAt = time
        let delay = max(0, time - CACurrentMediaTime()) + 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.releaseAt = nil
            self.republish?()
        }
    }

    private func postItem(_ key: Int) -> NewsPostRowItem? {
        lock.lock()
        defer { lock.unlock() }
        return items[key] as? NewsPostRowItem
    }

    func openPeer(_ key: Int) {
        guard let item = postItem(key) else { return }
        item.arguments.openPeer(item.post)
    }

    func openTile(_ key: Int, _ index: Int) {
        postItem(key)?.openGallery(index, source: { [weak self] tile in self?.galleryProxy(key: key, index: tile) })
    }

    static let readerFeedbackDelay: Double = 0.15

    func swipe(_ key: Int, _ action: String) {
        guard let item = postItem(key) else { return }
        NewsFeedTrace.log("feedback swipe \(action) key \(key) post \(item.post.identity) reader \(item.isReader)")
        switch action {
        case "displayMode":
            item.arguments.toggleDisplayMode(item.post)
        case "interesting":
            if item.isReader, item.swipes, item.feedback?.liked != true {
                burst(key, "interesting")
            }
            item.perform(.interesting)
        case "swipeNotInterested":
            item.perform(.notInterested)
        case "notInterested":
            guard item.isReader, item.swipes, !NewsMorphMotion.reducesMotion else {
                item.perform(.notInterested)
                return
            }
            lock.lock()
            let pending = burstTimes[key]?.kind == action
            lock.unlock()
            guard !pending else { return }
            burst(key, action)
            DispatchQueue.main.asyncAfter(deadline: .now() + NewsFeedRows.readerFeedbackDelay) {
                item.perform(.notInterested)
            }
        default:
            break
        }
    }

    private func burst(_ key: Int, _ kind: String) {
        lock.lock()
        burstTimes[key] = NewsPostBurst(kind: kind, at: CACurrentMediaTime())
        lock.unlock()
        republish?()
    }

    func menu(_ key: Int) -> Value {
        postItem(key)?.menuValue(key: key) ?? .list([])
    }

    func showPostMenu(_ key: Int) {
        guard let view, let item = postItem(key) else { return }
        let items = item.menuValue(key: key)
        var options = LoomMenuOptions(event: NSApp.currentEvent)
        menuShown = true
        options.onClose = { [weak self] in
            self?.menuShown = false
            self?.menuClosedAt = CACurrentMediaTime()
        }
        if item.isReader, item.swipes || item.feedback == nil {
            let reactions = reactionAccess.contextReactions(message: item.post.message, peerId: item.post.peer.id)
            if !reactions.isEmpty, let panel = AppActions.perform(.newsReactionsPanel, item.context, (reactions, { [weak self, weak item] reaction, rect in
                LoomMenuPresenter.closeAll()
                guard let self, let item else { return }
                if item.chosenReactions.contains(reaction) {
                    self.pulseReaction(key, NewsPostReactionChip.id(reaction))
                } else {
                    self.expectLanding(key, reaction: reaction, from: rect)
                }
                item.toggleReaction(reaction)
            })) ?? nil {
                options.topPanel = panel
            }
        }
        view.withMenu(options) {
            _ = view.handle("postMenuShow", [items])
        }
    }

    private var reactionIconNames: [MessageReaction.Reaction: String] = [:]
    private var reactionIconFiles: ObjectIdentifier?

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
        landings[key] = NewsReactionLandingRequest(chip: NewsPostReactionChip.id(reaction), reaction: reaction, from: from, deadline: CACurrentMediaTime() + 1.5)
        scheduleLandingCheck()
    }

    private func scheduleLandingCheck() {
        guard !landingScheduled else { return }
        landingScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
            guard let self else { return }
            self.landingScheduled = false
            self.checkLandings()
        }
    }

    private func checkLandings() {
        let now = CACurrentMediaTime()
        for (key, landing) in landings {
            guard now <= landing.deadline else {
                landings[key] = nil
                continue
            }
            guard let item = postItem(key), item.expandedLayout?.reactions?.chips.contains(where: { $0.id == landing.chip && $0.chosen }) == true,
                  let view, let window = view.window, let element = element(NewsFeedRows.reactionElementId(key, landing.chip)) else { continue }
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
                if flies {
                    self?.pulseReaction(key, chip)
                }
            }))
        }
        if !landings.isEmpty {
            scheduleLandingCheck()
        }
    }

    private func conceal(_ key: Int, chip: String, _ hidden: Bool) {
        if hidden {
            concealedReactions[key] = chip
        } else if concealedReactions[key] == chip {
            concealedReactions[key] = nil
        } else {
            return
        }
        republish?()
    }

    static func reactionElementId(_ key: Int, _ chip: String) -> String {
        "news_reaction_\(key)_\(chip)"
    }

    private func setFileProgress(_ key: Int, _ index: Int, _ progress: Double?) {
        lock.lock()
        var files = fileProgress[key] ?? [:]
        files[index] = progress
        fileProgress[key] = files.isEmpty ? nil : files
        lock.unlock()
        republish?()
    }

    func showFileProgress(_ key: Int, _ index: Int, _ progress: Double?) {
        setFileProgress(key, index, progress)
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
            setFileProgress(key, index, nil)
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
            self.setFileProgress(key, index, 0)
            fetches.add(messageMediaFileInteractiveFetched(context: context, messageId: file.message.id, messageReference: MessageReference(file.message), file: file.file, userInitiated: true).startStandalone())
            fetches.add((status |> deliverOnMainQueue).startStandalone(next: { [weak self] update in
                guard let self, self.fileFetches[id] === fetches else { return }
                switch update {
                case let .Fetching(_, progress):
                    self.setFileProgress(key, index, Double(progress))
                case .Local:
                    self.fileFetches[id] = nil
                    fetches.dispose()
                    self.setFileProgress(key, index, nil)
                    NewsFeedTrace.log("file \(id) downloaded, open")
                    AppActions.perform(.newsQuickLook, context, (file.file, file.message))
                case .Remote, .Paused:
                    break
                }
            }))
        })
    }

    private func pulseReaction(_ key: Int, _ id: String) {
        lock.lock()
        reactionPulses[key] = NewsReactionPulse(id: id, at: CACurrentMediaTime())
        lock.unlock()
        republish?()
    }

    func menuPick(_ key: Int, _ action: String) {
        if action == "showMenu" {
            showPostMenu(key)
            return
        }
        if action.hasPrefix("link:") {
            let target = String(action.dropFirst("link:".count))
            let layout = postItem(key)?.expandedLayout
            if layout?.body?.drawn?.openLink(target) != true {
                _ = layout?.preview?.drawnPreview?.openLink(target)
            }
            return
        }
        if action.hasPrefix("preview:") {
            _ = postItem(key)?.expandedLayout?.preview?.drawnPreview?.open(String(action.dropFirst("preview:".count)))
            return
        }
        if action.hasPrefix("file:"), let index = Int(action.dropFirst("file:".count)) {
            toggleFile(key, index)
            return
        }
        if NewsPostStars.handles(action) {
            if let item = postItem(key), item.isReader {
                NewsPostStars.perform(action, context: item.context, messageId: item.post.message.id, sent: { [weak self] in
                    self?.pulseReaction(key, NewsPostReactionChip.id(.stars))
                    self?.expectLanding(key, reaction: .stars, from: nil)
                })
            }
            return
        }
        if action.hasPrefix("react:"), let item = postItem(key), item.isReader {
            let id = String(action.dropFirst("react:".count))
            pulseReaction(key, id)
            if let reaction = NewsPostReactionChip.reaction(id), !item.chosenReactions.contains(reaction) {
                expectLanding(key, reaction: reaction, from: nil)
            }
        }
        let anchor: NSView? = action == "shareExternally" ? (view?.interactionView(id: NewsFeedRows.blockElementId(key)) ?? view) : view
        postItem(key)?.performMenu(action, anchor: anchor)
    }

    private func element(_ id: String) -> Element? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        return view.element(id: id, within: scroll)
    }

    func closeReveal(animated: Bool = true) {
        view?.closeReveal(animated: animated)
    }

    func activate(_ key: Int) {
        lock.lock()
        let item = items[key]
        lock.unlock()
        (item as? NewsEmptyRowItem)?.action?()
    }

    private var restoredCache: [Int: (item: NewsPostRowItem, width: CGFloat, value: Value)] = [:]

    private func restoredRecord(key: Int, panel: NewsPostFeedbackRowItem, width: CGFloat) -> Value {
        if restoredCache.count > 16 {
            restoredCache = restoredCache.filter { items[$0.key] != nil }
        }
        guard let post = panel.restoring else {
            restoredCache[key] = nil
            return .null
        }
        if let cached = restoredCache[key], cached.item === post, cached.width == width {
            return cached.value
        }
        if width > 0 {
            _ = post.makeSize(width)
        }
        images.replace(row: key, specs: post.imageSpecs)
        galleryImages[key] = post.galleryTileNames
        let value = post.record(key: key, width: width, times: NewsPostRowTimes(), avatar: LoomPeerAvatars.name(post.post.peer.id), state: NewsPostRowState())
        restoredCache[key] = (post, width, value)
        return value
    }

    func feedback(_ key: Int, _ action: String) {
        lock.lock()
        let item = items[key]
        lock.unlock()
        NewsFeedTrace.log("feedback action \(action) key \(key) panel \(item is NewsPostFeedbackRowItem)")
        (item as? NewsPostFeedbackRowItem)?.perform(action)
    }

    func interest(_ key: Int, _ id: Int32) {
        let origin = tapOrigin(key: key, id: id)
        lock.lock()
        let item = items[key]
        if let origin { interestTaps[key] = (id, origin) }
        lock.unlock()
        (item as? NewsInterestsRowItem)?.toggle(id)
    }

    private func tapOrigin(key: Int, id: Int32) -> CGPoint? {
        guard let view, let event = NSApp.currentEvent, event.window === view.window, event.type == .leftMouseUp || event.type == .leftMouseDown, let element = self.element(NewsInterestsRowItem.chipElementId(key: key, id: id)) else { return nil }
        let rect = view.rect(of: element)
        let point = view.convert(event.locationInWindow, from: nil)
        guard rect.contains(point) else { return nil }
        return CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
    }

    private static func record(_ key: Int, _ item: NewsRow, width: CGFloat) -> Value {
        if let item = item as? NewsShimmerRowItem {
            return .record([
                "key": .int(key),
                "kind": .string("shimmer"),
                "skeleton": item.metrics.skeleton(width: width, height: item.height),
            ])
        }
        if let item = item as? NewsEmptyRowItem {
            return .record([
                "key": .int(key),
                "kind": .string("empty"),
                "text": .string(item.text),
                "action": item.actionTitle.map(Value.string) ?? .null,
            ])
        }
        return .record(["key": .int(key), "kind": .string("none")])
    }

    func isMorphing(_ stableId: AnyHashable) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let key = keys[stableId], let until = morphUntil[key] else { return false }
        return until > CACurrentMediaTime()
    }

    func stickyAvatarRecord(for item: NewsPostRowItem, owner: NewsPostRowItem, x: CGFloat, y: CGFloat) -> Value? {
        guard let itemKey = key(of: item), let ownerKey = key(of: owner) else { return nil }
        lock.lock()
        let morphing = morphUntil[ownerKey].map { $0 > CACurrentMediaTime() } ?? false
        lock.unlock()
        var fields: [String: Value] = [:]
        fields["key"] = .int(itemKey)
        fields["match"] = .int(ownerKey)
        fields["avatar"] = .string(LoomPeerAvatars.name(item.post.peer.id))
        fields["name"] = .string(item.nameText.string)
        fields["x"] = .double(Double(x))
        fields["y"] = .double(Double(y))
        fields["morph"] = morphing ? NewsMorphMotion.record : NewsMorphMotion.idle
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
                let shown = element(NewsFeedRows.elementId(key)).map { near.intersects(view.rect(of: $0)) } ?? false
                if shown, let item = items[key] {
                    records.append(record)
                    retained[key] = item
                } else if headers, let post = items[key] as? NewsPostRowItem {
                    records.append(NewsFeedRows.headerStub(key: key, post: post))
                } else {
                    records.append(NewsFeedRows.stubRecord(key: key, height: CGFloat(fields["height"]?.asDouble ?? 0)))
                }
            case "feedback", "interests":
                records.append(record)
                if let item = items[key] {
                    retained[key] = item
                }
            default:
                records.append(record)
            }
        }
        return (records, retained, keyMap, next)
    }

    func unload(retaining retained: [Int: NewsRow]) {
        lock.lock()
        items = retained
        feedbackTimes = [:]
        interestToggles = [:]
        interestTaps = [:]
        postTimes = [:]
        morphUntil = [:]
        freshTimes = [:]
        burstTimes = [:]
        reactionPulses = [:]
        concealedReactions = [:]
        landings = [:]
        cascadeTimes = [:]
        galleryImages = [:]
        postCache = [:]
        restoredCache = [:]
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
        var order: [Int] = []
        order.reserveCapacity(snapshot.records.count)
        for record in snapshot.records {
            if case let .record(fields) = record, let key = fields["key"]?.asInt {
                order.append(key)
            }
        }
        var tiles: [Int: [String]] = [:]
        for (key, item) in snapshot.retained {
            let post = (item as? NewsPostRowItem) ?? (item as? NewsPostFeedbackRowItem)?.restoring
            guard let post, post.hasPayload else { continue }
            images.replace(row: key, specs: post.imageSpecs)
            tiles[key] = post.galleryTileNames
        }
        lock.lock()
        galleryImages.merge(tiles) { $1 }
        for (stableId, key) in snapshot.keyMap where keys[stableId] == nil {
            keys[stableId] = key
        }
        nextKey = max(nextKey, snapshot.nextKey)
        for (key, item) in snapshot.retained {
            items[key] = item
        }
        published = order.count == snapshot.records.count ? snapshot.records : []
        publishedIndex = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        self.order = order
        lock.unlock()
    }

    func row(forKey key: Int) -> NewsRow? {
        lock.lock()
        defer { lock.unlock() }
        return items[key]
    }

    func rowTop(key: Int) -> CGFloat? {
        guard let view, let scroll = view.scrollElement(id: scrollId), let row = element(NewsFeedRows.elementId(key)) else { return nil }
        return view.rect(of: row).minY - view.rect(of: scroll).minY
    }

    func rowHeight(key: Int) -> CGFloat? {
        guard let view, let row = element(NewsFeedRows.elementId(key)) else { return nil }
        return view.rect(of: row).height
    }

    func visible() -> Visible? {
        guard let view, let scroll = view.scrollElement(id: scrollId) else { return nil }
        let viewport = view.rect(of: scroll)
        lock.lock()
        let keyed = order.compactMap { key in items[key].map { (key, $0) } }
        lock.unlock()
        var rows: [(item: NewsRow, frame: CGRect)] = []
        for (key, item) in keyed {
            guard let element = self.element(NewsFeedRows.elementId(key)) else { continue }
            let frame = view.rect(of: element)
            guard frame.intersects(viewport) else { continue }
            if let post = item as? NewsPostRowItem {
                syncGalleryOffset(post)
            }
            rows.append((item, frame))
        }
        return Visible(viewport: viewport, rows: rows)
    }

    func syncGalleryOffset(_ item: NewsPostRowItem) {
        guard item.isExpanded, item.galleryOffset != 0, let key = key(of: item), view != nil else {
            if !item.isExpanded {
                item.galleryOffset = 0
            }
            return
        }
        item.galleryOffset = element(NewsFeedRows.galleryElementId(key))?.scrollOffset.x ?? 0
    }

    func scrollToTop() {
        guard let view else { return }
        view.updateNow()
        guard let scroll = view.scrollElement(id: scrollId) else { return }
        view.scroll(scroll, toOffset: 0, animated: false)
    }

    func slotContent(_ source: String) -> SlotContent? {
        let parts = source.split(separator: ":")
        guard parts.count == 2, let key = Int(parts[1]), let item = postItem(key), let layout = item.expandedLayout else { return nil }
        let content: NewsNativePostContent?
        switch parts[0] {
        case "news-body":
            content = layout.body
        case "news-preview":
            content = layout.preview
        default:
            return nil
        }
        return SlotContent(content: content, recommendation: item.post.recommendation(for: item.post.message.id), surface: item.post.surface)
    }

    var accountMedia: LoomNativeControlFactory?
    private let slots = NSHashTable<NewsNativePostSlot>.weakObjects()

    func openLink(atWindowPoint point: NSPoint, in window: NSWindow) -> Bool {
        for slot in slots.allObjects where slot.window === window && !slot.isHiddenOrHasHiddenAncestor {
            if slot.openLink(atWindowPoint: point) {
                return true
            }
        }
        return false
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self else { return nil }
            let source = element.style.image
            if source.hasPrefix("peerStatus:") {
                return self.accountMedia?(element, changed).map(NewsFollowingControl.init)
            }
            if source.hasPrefix("emoji:") || source.hasPrefix(LoomStickerFiles.prefix) || source.hasPrefix("starsEffect:") || source.hasPrefix("lottie:") {
                return self.accountMedia?(element, changed).map(NewsFollowingControl.init)
            }
            guard source.hasPrefix("news-body:") || source.hasPrefix("news-preview:") else { return nil }
            let control = NewsPostSlotControl(rows: self)
            if let slot = control.view as? NewsNativePostSlot {
                self.slots.add(slot)
            }
            return control
        }
    }

    private func galleryProxy(key: Int, index: Int) -> NSView? {
        guard let view, view.window != nil, let tile = self.element(NewsFeedRows.tileElementId(key, index)) else { return nil }
        if let gallery = self.element(NewsFeedRows.galleryElementId(key)) {
            let viewport = view.rect(of: gallery)
            let frame = view.rect(of: tile)
            if frame.minX < viewport.minX {
                view.scroll(gallery, byX: frame.minX - viewport.minX)
            } else if frame.maxX > viewport.maxX {
                view.scroll(gallery, byX: frame.maxX - viewport.maxX)
            }
        }
        return view.interactionView(id: NewsFeedRows.tileElementId(key, index))
    }

    func allowsReveal() -> Bool {
        guard let view, let window = view.window else { return true }
        lock.lock()
        let now = CACurrentMediaTime()
        if morphUntil.values.contains(where: { $0 > now }) {
            lock.unlock()
            return false
        }
        let galleries = galleryImages.filter { !$0.value.isEmpty }.map { $0.key }
        let layout = items.values.lazy.compactMap { ($0 as? NewsPostRowItem)?.context.layout }.first
        lock.unlock()
        if layout == .minimisize { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        for key in galleries {
            guard let gallery = self.element(NewsFeedRows.galleryElementId(key)), gallery.contentSize.width > gallery.frame.width + 1 else { continue }
            if view.rect(of: gallery).contains(point) { return false }
        }
        return true
    }

    private func galleryScrolled(_ id: String, offset: CGFloat) {
        guard let key = Int(id.dropFirst("news_gallery_".count)), let item = postItem(key) else { return }
        item.galleryOffset = offset
        item.arguments.recordReadActivity()
        galleryMoved?()
    }

    private func attachScrollObserver() {
        guard scrollObserver == nil, scrolled != nil, let view else { return }
        scrollObserver = view.addScrollObserver(strips: true) { [weak self] element in
            guard let self else { return }
            let id = element.style.id
            if id.hasPrefix("news_gallery_") {
                self.galleryScrolled(id, offset: element.scrollOffset.x)
            } else if id == self.scrollId {
                self.scrolled?()
            }
        }
    }
}

final class NewsFollowingControl: LoomNativeControl {
    private let control: LoomNativeControl

    init(_ control: LoomNativeControl) {
        self.control = control
    }

    var view: NSView { control.view }

    var followsAncestorOpacity: Bool { true }

    var followsAncestorMotion: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let layer = control.view.layer
        let followed = layer?.opacity
        control.update(element, theme: theme, animated: animated)
        if let layer, let followed, layer.opacity != followed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = followed
            CATransaction.commit()
        }
    }

    func frame(for rect: CGRect) -> CGRect {
        control.frame(for: rect)
    }
}
