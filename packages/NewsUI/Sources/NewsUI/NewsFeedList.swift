import PlatformServices
import Foundation
import LoomCore
import LoomUI
import NewsRules
import SwiftSignalKit

func newsAfter(_ seconds: Double, _ action: @escaping () -> Void) -> Disposable {
    (Signal<Void, NoError>.single(Void()) |> delay(seconds, queue: .mainQueue())).startStrict(next: { _ in action() })
}

final class NewsLoomSurface {
    weak var view: LoomView?
    let maximumWidth: CGFloat?
    let contentInset: CGFloat

    init(maximumWidth: CGFloat? = nil, contentInset: CGFloat = 0) {
        self.maximumWidth = maximumWidth
        self.contentInset = contentInset
    }

    var bounds: NSRect {
        var bounds = view?.bounds ?? .zero
        if let maximumWidth { bounds.size.width = min(bounds.width, maximumWidth) }
        return bounds
    }
}

final class NewsFeedList {
    private static let placementWatchDuration: CFTimeInterval = 0.6
    private static let placementWatchInterval: Double = 1.0 / 60.0
    private static let settleAfterWake: CFTimeInterval = 0.05
    private static let evictIdle: Double = 0.25
    private static let teardownSlice = 20
    private static let userMomentumWindow: CFTimeInterval = 1.5
    private static let reliefDelay: Double = 1
    private static var teardownDelay: Double { NewsUnload.enabled ? NewsUnload.delay + NewsUnload.teardownMargin : 180 }

    let rows: NewsFeedRows
    let scrollId: String
    let surface: NewsLoomSurface
    let jumpProbe: NewsScrollJumpProbe?
    var insetsChanged: (() -> Void)?
    var onTeardown: (() -> Void)?
    var restoreReading: NewsFeedModeAnchor?

    private var layout = NewsListRows()
    private(set) var isDormant = false
    private(set) var isTornDown = false
    private(set) var isUnloaded = false
    private(set) var isRestoring = false
    private(set) var fillStats: (passes: Int, fill: Double, layout: Double, maxFill: Double, maxLayout: Double) = (0, 0, 0, 0, 0)
    private(set) var republishCount = 0
    private(set) var lastModeSwitch: (ms: Double, built: Int, offsetDelta: CGFloat, at: CFTimeInterval, records: Double, flush: Double, layout: Double, render: Double, created: Int)?

    private var keys: Value = .list([])
    private var publish: ((Value) -> Void)?
    private lazy var sticky = NewsStickyAvatarCoordinator(rows: rows)
    private var insets = NSEdgeInsets()
    private var scrollListeners: [() -> Void] = []
    private var rangeListeners: [() -> Void] = []
    private var edgeHandler: ((NewsListEdge) -> Void)?
    private var lastRange = NSMakeRange(NSNotFound, 0)
    private var lastOffset: CGFloat = 0
    private var edges = NewsListEdges()
    private var liveObserver: (view: LoomView, id: Int)?
    private var liveStarted: [() -> Void] = []
    private var liveEnded: [() -> Void] = []
    private var publishedWidth: CGFloat = 0
    private var heldDocumentOffset: CGFloat?
    private var avatarsRigid = false
    private var avatarsRigidGeneration = 0
    private var placedViewportTop: CGFloat?
    private var shiftingProgrammatically = false
    private var switchRange: Range<CGFloat>?
    private var placementWatchUntil: CFTimeInterval = 0
    private let prefetcher: NewsPayloadPrefetcher
    private var republishPending = false
    private var pacing = NewsListPacing()
    private var parked = NewsParkedUpdates()
    private var parkedApplyScheduled = false
    private var lastEvictionTop: CGFloat?
    private var teardownGeneration = 0
    private var restoreAnchor: LoomView.LoomScrollPosition?
    private var restoreOffset: CGFloat?
    private var restoreHeld = false
    private var scrollReason: (reason: String, at: CFTimeInterval)?
    private var userScrollUntil: CFTimeInterval = 0
    private var userScrollStarted: CFTimeInterval = 0
    private var loggedUnknownMove = false
    private var speed = NewsScrollSpeed()
    private var reportedPlaceholders = Set<Int>()
    private var momentumMerges = NewsWaitingUpdates()
    private var absorbsScrollShift = false

    private lazy var evictionTimer = NewsDeadlineTimer { [weak self] in
        guard let self, !self.isParked, let last = self.lastEvictionTop, abs(self.documentOffset.y + self.insets.top - last) > self.frame.height else { return }
        self.republishRows()
    }
    private lazy var teardownTimer = NewsDeadlineTimer { [weak self] in self?.tearDown() }
    private lazy var reliefTimer: NewsDeadlineTimer = NewsDeadlineTimer { [weak self] in
        guard let self else { return }
        if let last = self.speed.sampledAt, ProcessInfo.processInfo.systemUptime - last < Self.reliefDelay {
            self.reliefTimer.schedule(after: Self.reliefDelay)
            return
        }
        LoomCaches.relieveAllocatorSoon(after: 0)
    }
    private lazy var republishTimer = NewsDeadlineTimer { [weak self] in self?.flushRepublish() }
    private lazy var fillTimer = NewsDeadlineTimer { [weak self] in
        guard let self, !self.isParked else { return }
        self.runFill()
    }
    private lazy var placementTimer: NewsDeadlineTimer = NewsDeadlineTimer { [weak self] in
        guard let self else { return }
        self.resyncWithDrawnOffset()
        if ProcessInfo.processInfo.systemUptime < self.placementWatchUntil {
            self.placementTimer.scheduleIfIdle(after: Self.placementWatchInterval)
        }
    }
    private lazy var momentumTimer: NewsDeadlineTimer = NewsDeadlineTimer { [weak self] in
        guard let self, self.momentumMerges.count > 0 else { return }
        if self.isMoving {
            self.momentumTimer.scheduleIfIdle(after: 0.1)
            return
        }
        self.applyMomentumMerges()
    }
    private lazy var holdTimer = NewsDeadlineTimer { [weak self] in self?.didScroll() }

    init(scope: Int, scrollId: String, surface: NewsLoomSurface, keyOffset: Int = 0) {
        rows = NewsFeedRows(scope: scope, scrollId: scrollId, keyOffset: keyOffset)
        self.scrollId = scrollId
        self.surface = surface
        prefetcher = NewsPayloadPrefetcher(label: scrollId)
        jumpProbe = NewsScrollJumpProbe.make(name: scrollId)
        prefetcher.delivered = { [weak self] job, payload, elapsed in self?.attachPrefetched(job, payload, elapsed: elapsed) }
        rows.scrolled = { [weak self] in self?.didScroll() }
        rows.republish = { [weak self] in self?.republishRows() }
        rows.galleryMoved = { [weak self] in self?.refreshStickyAvatars() }
        jumpProbe?.attach(self)
    }

    deinit {
        if let liveObserver { liveObserver.view.removeLiveScrollObserver(liveObserver.id) }
    }

    func quietRows(adding added: Set<AnyHashable>, removing removed: Set<AnyHashable>) {
        setQuietRows(rows.quietRows.subtracting(removed).union(added))
    }

    func clearQuietRows() { setQuietRows([]) }

    private func setQuietRows(_ next: Set<AnyHashable>) {
        guard next != rows.quietRows else { return }
        rows.quietRows = next
        republishRows()
    }

    var headersOnly = false {
        didSet {
            guard headersOnly != oldValue else { return }
            if !isTornDown { rows.dropsAll = headersOnly }
            if headersOnly { prefetcher.cancel() }
            NewsFeedTrace.log("\(scrollId) headers only \(headersOnly)")
            republishRows()
        }
    }

    private var isParked: Bool { isDormant && view?.window == nil }
    var publishedRecords: [Value] { keys.asList ?? [] }
    var view: LoomView? { surface.view }
    var feedScroll: Element? { view?.scrollElement(id: scrollId) }
    var allItems: [NewsRow] { layout.items }
    var documentSize: NSSize { NSSize(width: frame.width, height: layout.totalHeight) }
    var count: Int { layout.items.count }
    private var listFrame: NewsListFrame { NewsListFrame(height: frame.height, topInset: insets.top, bottomInset: insets.bottom) }
    private var currentVelocity: CGFloat { speed.velocity(at: ProcessInfo.processInfo.systemUptime) }
    var isUserScrolling: Bool { ProcessInfo.processInfo.systemUptime < userScrollUntil }

    var frame: NSRect {
        var frame = surface.bounds
        if surface.maximumWidth != nil, let scroll = feedScroll, scroll.frame.height > 0 {
            frame.size.height = scroll.frame.height
            frame.size.width = max(0, scroll.frame.width - surface.contentInset * 2)
        }
        return frame
    }

    var documentOffset: NSPoint {
        NSPoint(x: 0, y: (feedScroll?.scrollOffset.y ?? 0) - insets.top)
    }

    var contentInsets: NSEdgeInsets {
        get { insets }
        set {
            guard newValue.top != insets.top || newValue.bottom != insets.bottom else { return }
            jumpProbe?.begin("insets \(Int(newValue.top)) \(Int(newValue.bottom))")
            defer { jumpProbe?.end() }
            insets = newValue
            insetsChanged?()
            if !updateFillingRows(), syncStickyAvatars() { view?.updateNow() }
        }
    }

    @discardableResult
    private func publishKeys(_ records: [Value], onlyIfChanged: Bool = false, traced: Bool = true) -> Bool {
        let updated = Value.list(records)
        if onlyIfChanged, updated == keys { return false }
        keys = updated
        if traced { NewsFeedTrace.section("publish") { publish?(keys) } } else { publish?(keys) }
        return true
    }

    @discardableResult
    private func publishRefreshedAvatars(_ ids: Set<AnyHashable>) -> Bool {
        guard !ids.isEmpty, let refreshed = NewsFeedTrace.section("avatars", { rows.refreshAvatars(ids) }) else { return false }
        publishKeys(refreshed)
        return true
    }

    private func clearRestoreState(releaseHold: Bool = false) {
        if releaseHold, restoreHeld, let view, let held = feedScroll {
            view.setScrollPosition(nil, in: held, updateImmediately: false)
        }
        restoreHeld = false
        isRestoring = false
        restoreAnchor = nil
        restoreOffset = nil
    }

    private func clearParkedState() {
        parked = NewsParkedUpdates()
        republishPending = false
    }

    private func placedRow(key: Int) -> (item: NewsRow, top: CGFloat, bottom: CGFloat)? {
        guard let item = rows.row(forKey: key), let top = layout.top(stableId: item.stableId) else { return nil }
        return (item, top, top + item.height)
    }

    private func viewport(top: CGFloat? = nil, height: CGFloat? = nil) -> NewsListViewport {
        NewsListViewport(top: top ?? documentOffset.y + insets.top, height: height ?? frame.height, velocity: currentVelocity)
    }

    private func setReach(top: CGFloat, showing range: Range<CGFloat>? = nil) {
        let viewport = viewport(top: top)
        rows.reach.build = range ?? viewport.build
        rows.reach.visible = range ?? viewport.visible
        rows.reach.kept = viewport.kept(dormant: isDormant)
        rows.reach.headHeight = viewport.height
    }

    private func trimDormant() {
        guard frame.height > 0, !allItems.isEmpty else { return }
        NewsFeedTrace.section("trim") {
            let viewport = viewport()
            rows.reach.kept = viewport.kept(dormant: isDormant)
            rows.reach.headHeight = viewport.height
            let records = rows.update(allItems, width: frame.width)
            relieveAllocatorAfterRelease()
            publishKeys(records, onlyIfChanged: true, traced: false)
        }
        NewsFeedTrace.log("\(scrollId) trimmed rows \(allItems.count) evicted \(rows.evictedCount)")
    }

    func setDormant(_ dormant: Bool) {
        guard dormant != isDormant else { return }
        isDormant = dormant
        NewsFeedTrace.log("\(scrollId) dormant \(dormant) pending \(republishPending) parked \(parked.count) placeholders \(rows.stubbedKeys.count)")
        if dormant {
            prefetcher.cancel()
            teardownTimer.schedule(after: Self.teardownDelay)
            if parked.count == 0, !republishPending { trimDormant() }
            return
        }
        teardownTimer.cancel()
        if isTornDown {
            isTornDown = false
            teardownGeneration += 1
            rows.dropsAll = headersOnly
            republishPending = true
            NewsFeedTrace.log("\(scrollId) restore after teardown rows \(allItems.count)")
        }
        if parked.count > 0 { applyParked() } else if republishPending { flushRepublish() } else { scheduleFill() }
        updatePrefetch()
        DispatchQueue.main.async { [weak self] in self?.updatePrefetch() }
    }

    private func tearDown() {
        guard isDormant, !isTornDown, !allItems.isEmpty else { return }
        isTornDown = true
        prefetcher.cancel()
        teardownGeneration += 1
        let generation = teardownGeneration
        let ids = allItems.map(\.stableId)
        var steps: [() -> Void] = stride(from: 0, to: ids.count, by: Self.teardownSlice).map { start in
            let slice = Array(ids[start ..< min(start + Self.teardownSlice, ids.count)])
            return { [weak self] in
                guard let self, generation == self.teardownGeneration, self.isDormant, self.isTornDown else { return }
                NewsFeedTrace.section("teardown") {
                    if let dropped = self.rows.drop(slice) { self.publishKeys(dropped, traced: false) }
                }
            }
        }
        steps.append { [weak self] in
            guard let self, generation == self.teardownGeneration, self.isDormant, self.isTornDown else { return }
            self.rows.dropsAll = true
            NewsFeedTrace.section("teardown") { _ = self.placeStickyAvatars(rebuildsOverlay: true) }
            self.onTeardown?()
            NewsFeedTrace.log("\(self.scrollId) teardown rows \(self.allItems.count) released \(self.rows.releasedCount)")
            self.reliefTimer.schedule(after: Self.reliefDelay)
        }
        NewsIdlePasses.run("\(scrollId).teardown", steps)
    }

    func noteProgrammaticScroll(_ reason: String) {
        scrollReason = (reason, ProcessInfo.processInfo.systemUptime)
    }

    func recentProgrammaticScroll(within window: CFTimeInterval) -> String? {
        scrollReason.flatMap { ProcessInfo.processInfo.systemUptime - $0.at < window ? $0.reason : nil }
    }

    func modelScreenTop(key: Value) -> CGFloat? {
        key.asInt.flatMap(placedRow).map { $0.top - documentOffset.y }
    }

    func takeSnapshot(headers: Bool) -> NewsFeedListSnapshot? {
        guard !isUnloaded, let view, let scroll = feedScroll, let taken = rows.snapshot(band: NewsUnload.band, headers: headers) else { return nil }
        let anchor = view.scrollPosition(of: scroll)
        let top = anchor.flatMap { $0.key.asInt }.flatMap { rows.row(forKey: $0) }?.feedPost?.identity
        return NewsFeedListSnapshot(records: taken.records, avatars: sticky.overlayValue, retained: taken.retained, keyMap: taken.keyMap, nextKey: taken.nextKey, anchor: anchor, scrollOffset: scroll.scrollOffset.y, topIdentity: top)
    }

    func unload(retaining retained: [Int: NewsRow]) {
        teardownTimer.cancel()
        evictionTimer.cancel()
        prefetcher.cancel()
        _ = momentumMerges.take()
        clearParkedState()
        if let liveObserver { liveObserver.view.removeLiveScrollObserver(liveObserver.id) }
        liveObserver = nil
        layout.removeAll()
        keys = .list([])
        lastRange = NSMakeRange(NSNotFound, 0)
        lastOffset = 0
        heldDocumentOffset = nil
        placedViewportTop = nil
        reportedPlaceholders = []
        speed = NewsScrollSpeed()
        publishedWidth = 0
        isTornDown = false
        teardownGeneration += 1
        rows.dropsAll = headersOnly
        sticky.reset()
        rows.unload(retaining: retained)
        isUnloaded = true
        clearRestoreState()
        NewsFeedTrace.log("\(scrollId) unload restore unloaded retained \(retained.count)")
        reliefTimer.schedule(after: Self.reliefDelay)
    }

    func restore(_ snapshot: NewsFeedListSnapshot?) {
        isUnloaded = false
        guard let snapshot else { return }
        rows.restore(snapshot)
        sticky.reset(overlay: snapshot.avatars)
        restoreAnchor = snapshot.anchor
        restoreOffset = snapshot.scrollOffset
        isRestoring = true
        publishKeys(snapshot.records, traced: false)
        NewsFeedTrace.log("\(scrollId) unload restore snapshot shown records \(snapshot.records.count) top \(snapshot.topIdentity ?? "-")")
    }

    func placeRestored() {
        guard isRestoring, let view, let scroll = feedScroll else { return }
        noteProgrammaticScroll("restore placement")
        view.updateNow()
        if let anchor = restoreAnchor {
            view.setScrollPosition(anchor, in: scroll, updateImmediately: true)
            if let offset = restoreOffset, abs(scroll.scrollOffset.y - offset) < 0.5 {
                view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            } else {
                restoreHeld = true
                NewsFeedTrace.log("\(scrollId) restore anchor held \(anchor.key) \(anchor.offset) at \(scroll.scrollOffset.y) wanted \(restoreOffset ?? -1)")
                observeLiveScroll()
            }
        } else if let offset = restoreOffset {
            view.scroll(scroll, toOffset: offset, animated: false)
        }
        restoreAnchor = nil
        restoreOffset = nil
        lastOffset = documentOffset.y
    }

    private func relieveAllocatorAfterRelease() {
        guard rows.releasedCount > 0 else { return }
        reliefTimer.schedule(after: Self.reliefDelay)
    }

    func firstRow(endingAfter y: CGFloat) -> Int { layout.firstRow(endingAfter: y) }

    private func updatePrefetch() {
        let viewport = viewport()
        guard !isDormant, !headersOnly, view?.window != nil, viewport.height > 0, count > 0, layout.isPlaced else {
            prefetcher.cancel()
            return
        }
        let candidates = viewport.prefetchOrder(layout, wants: Self.awaitsPayload)
        prefetcher.request(candidates.isEmpty ? [] : rows.payloadJobs(candidates))
    }

    private static func awaitsPayload(_ row: NewsRow) -> Bool { (row as? NewsPostRowItem)?.hasPayload == false }

    func prefetchPayloads(documentRange: Range<CGFloat>) {
        guard !isDormant, !headersOnly, count > 0, layout.isPlaced else { return }
        let candidates = allItems[layout.range(from: documentRange.lowerBound, to: documentRange.upperBound)].filter(Self.awaitsPayload)
        rows.reach.prepare(documentRange, at: ProcessInfo.processInfo.systemUptime)
        guard !candidates.isEmpty else { return }
        let jobs = rows.payloadJobs(candidates)
        NewsFeedTrace.log("\(scrollId) prefetch range \(Int(documentRange.lowerBound))..<\(Int(documentRange.upperBound)) jobs \(jobs.count)")
        prefetcher.request(jobs)
    }

    private func attachPrefetched(_ job: NewsPayloadPrefetcher.Job, _ payload: NewsPostRowPayload, elapsed: CFTimeInterval) {
        guard !isDormant, prefetcher.isWanted(job.item), rows.awaitsPayload(job) else {
            NewsFeedTrace.log("payload drop \(job.item.post.identity)")
            return
        }
        let height = job.item.height
        job.item.attachPayload(payload)
        NewsFeedTrace.log(String(format: "payload bg %@ %.2f ms", job.item.post.identity, elapsed * 1000))
        if job.item.height != height {
            newsJumpNote("\(scrollId) payload height \(job.item.post.identity) \(Int(height))->\(Int(job.item.height))")
            recomputeOffsets()
        }
        scheduleFill()
    }

    func republishRows() {
        republishPending = true
        guard !isParked else { return }
        republishTimer.scheduleIfIdle(after: pacing.republishDelay(at: ProcessInfo.processInfo.systemUptime))
    }

    private func flushRepublish() {
        guard republishPending, !isParked else { return }
        republishPending = false
        republishCount += 1
        let started = ProcessInfo.processInfo.systemUptime
        NewsFeedTrace.section("republish") {
            jumpProbe?.begin("republish")
            defer { jumpProbe?.end() }
            recomputeOffsets()
            let rowsChanged = applyRows()
            let stickyChanged = NewsFeedTrace.section("sticky") { syncStickyAvatars() }
            if rowsChanged || stickyChanged { NewsViewUpdates.shared.request(view) }
            scheduleFill()
        }
        pacing.republished(from: started, to: ProcessInfo.processInfo.systemUptime)
    }

    private func fillPriority() -> [Int] {
        let stubbed = rows.stubbedKeys
        let lazy = rows.lazyKeys
        guard !stubbed.isEmpty || !lazy.isEmpty else { return [] }
        return viewport(height: max(frame.height, 1)).fillOrder(lazy: lazy, stubbed: stubbed, place: { [self] in placedRow(key: $0).map { ($0.top, $0.bottom) } }, waits: { [self] in rows.row(forKey: $0).map(Self.awaitsPayload) ?? false })
    }

    private func scheduleFill() {
        guard !isParked, !headersOnly, !rows.stubbedKeys.isEmpty || !rows.lazyKeys.isEmpty else { return }
        fillTimer.scheduleIfIdle(after: pacing.fillDelay(at: ProcessInfo.processInfo.systemUptime))
    }

    private func runFill() {
        let priority = fillPriority()
        guard !priority.isEmpty else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let urgent = placedRow(key: priority[0]).map { viewport().isNear(top: $0.top, bottom: $0.bottom) } ?? false
        jumpProbe?.begin("fill \(priority.count)")
        defer { jumpProbe?.end() }
        let filled: [Value]? = NewsFeedTrace.section("fill") { rows.fill(priority: priority, budget: NewsFeedRows.recordBudget) }
        let filledAt = ProcessInfo.processInfo.systemUptime
        correctHeightDrift()
        if let filled {
            publishKeys(filled)
            if urgent { NewsViewUpdates.shared.request(view) }
        }
        let ended = ProcessInfo.processInfo.systemUptime
        pacing.fillCost = ended - started
        let fillCost = filledAt - started
        let layoutCost = ended - filledAt
        fillStats = (fillStats.passes + 1, fillStats.fill + fillCost, fillStats.layout + layoutCost, max(fillStats.maxFill, fillCost), max(fillStats.maxLayout, layoutCost))
        reportVisiblePlaceholders()
        scheduleFill()
    }

    private func reportVisiblePlaceholders() {
        guard NewsFeedTrace.enabled else { return }
        let stubbed = rows.stubbedKeys
        reportedPlaceholders.formIntersection(stubbed)
        guard !stubbed.isEmpty, view?.window != nil else { return }
        let top = documentOffset.y + insets.top
        let bottom = top + frame.height
        for key in stubbed where !reportedPlaceholders.contains(key) {
            if let row = placedRow(key: key), row.top < bottom, row.bottom > top {
                reportedPlaceholders.insert(key)
                NewsFeedTrace.log(String(format: "placeholder visible key %d velocity %.0f px/s", key, currentVelocity))
            }
        }
    }

    private var layoutDocumentY: CGFloat { heldDocumentOffset ?? documentOffset.y }

    private func landingTop(_ scroll: NewsFeedScroll, anchor: LoomView.LoomScrollPosition?) -> CGFloat {
        let held = anchor.flatMap { anchor in anchor.key.asInt.flatMap { rows.row(forKey: $0) }.map { ($0.stableId, anchor.offset) } }
        return layout.landingTop(scroll, held: held, viewportTop: documentOffset.y + insets.top, in: listFrame)
    }

    private func applyRows() -> Bool {
        if isParked {
            republishPending = true
            return false
        }
        guard !isRestoring, !isUnloaded else { return false }
        setReach(top: layoutDocumentY + insets.top, showing: switchRange)
        lastEvictionTop = layoutDocumentY + insets.top
        let records = NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) }
        newsJumpNote("\(scrollId) records keep \(rows.reach.kept.map { "\(Int($0.lowerBound))..<\(Int($0.upperBound))" } ?? "-") evicted \(rows.evictedCount) stubbed \(rows.stubbedKeys.count)")
        relieveAllocatorAfterRelease()
        publishedWidth = frame.width
        recomputeOffsets()
        updatePrefetch()
        return publishKeys(records, onlyIfChanged: true)
    }

    @discardableResult
    private func syncStickyAvatars() -> Bool {
        syncOffsetsIfNeeded()
        let change = placeStickyAvatars(rebuildsOverlay: true)
        return publishRefreshedAvatars(change.changedRowIds) || change.overlay
    }

    func holdAvatarsWithRows(until time: CFTimeInterval) {
        jumpProbe?.begin("avatars hold")
        defer { jumpProbe?.end() }
        avatarsRigid = true
        avatarsRigidGeneration += 1
        let generation = avatarsRigidGeneration
        publishRefreshedAvatars(sticky.suspend())
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - ProcessInfo.processInfo.systemUptime)) { [weak self] in
            self?.releaseAvatars(generation)
        }
    }

    private func releaseAvatars(_ generation: Int) {
        guard avatarsRigid, generation == avatarsRigidGeneration else { return }
        jumpProbe?.begin("avatars release")
        defer { jumpProbe?.end() }
        avatarsRigid = false
        recomputeOffsets()
        let change = placeStickyAvatars(rebuildsOverlay: true)
        publishRefreshedAvatars(change.changedRowIds)
        if change.any {
            withoutLayerActions { view?.updateNow() }
        }
    }

    private func placeStickyAvatars(rebuildsOverlay: Bool = false) -> NewsStickyAvatarCoordinator.Change {
        if isRestoring || isUnloaded || avatarsRigid || headersOnly {
            return NewsStickyAvatarCoordinator.Change(rows: false, overlay: false)
        }
        let viewportTop = layoutDocumentY + insets.top
        placedViewportTop = viewportTop
        return sticky.update(items: allItems, revision: layout.revision, itemById: { [weak self] id in self?.item(stableId: id) }, viewportTop: viewportTop, viewportInset: insets.top, viewportHeight: frame.height, rebuildsOverlay: rebuildsOverlay)
    }

    private func watchPlacement() {
        placementWatchUntil = ProcessInfo.processInfo.systemUptime + Self.placementWatchDuration
        placementTimer.scheduleIfIdle(after: Self.placementWatchInterval)
    }

    private func resyncWithDrawnOffset() {
        guard view?.window != nil else { return }
        if documentOffset.y != lastOffset {
            didScroll()
        } else if let placed = placedViewportTop, abs(documentOffset.y + insets.top - placed) > 0.5 {
            refreshStickyAvatars()
        }
    }

    private func refreshStickyAvatars() {
        let change = placeStickyAvatars()
        guard change.any else { return }
        newsJumpNote("\(scrollId) sticky refresh rows \(change.changedRowIds.count) overlay \(change.overlay)")
        publishRefreshedAvatars(change.changedRowIds)
        NewsViewUpdates.shared.request(view)
    }

    func playLens(stableIds: [AnyHashable], delay: Double, stagger: Double, landing: Bool = false) {
        let runs = layout.runs(of: stableIds, startingBefore: landing ? nil : frame.height)
        rows.markFresh(runs, now: ProcessInfo.processInfo.systemUptime, delay: delay, stagger: stagger, landing: landing)
        republishRows()
    }

    func playCascade(stagger: Double, maxIndex: Int) {
        let topInset = insets.top
        let viewport = NSMakeRect(0, documentOffset.y + topInset, frame.width, frame.height - topInset)
        let cascading: [NewsRow] = visibleItems(inset: topInset).filter { rectOf(item: $0).intersects(viewport) }
        rows.markCascade(cascading, now: ProcessInfo.processInfo.systemUptime, stagger: stagger, maxIndex: maxIndex)
        republishRows()
    }

    func closeRevealedRows() { rows.closeReveal() }

    func viewAttached() {
        rows.view = view
        observeLiveScroll()
    }

    func subscribe(view: LoomView?, update: @escaping (Value) -> Void) -> () -> Void {
        if let view {
            surface.view = view
            viewAttached()
        }
        publish = update
        update(keys)
        return { [weak self] in self?.publish = nil }
    }

    func subscribeAvatars(update: @escaping (Value) -> Void) -> () -> Void { sticky.subscribe(update: update) }
    func item(at index: Int) -> NewsRow? { allItems.indices.contains(index) ? allItems[index] : nil }
    func item(stableId: AnyHashable) -> NewsRow? { layout.item(stableId: stableId) }
    var shimmer: NewsShimmerRowItem? { item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem }
    func index(of item: NewsRow) -> Int? { layout.index(of: item) }

    func rectOf(index: Int) -> NSRect {
        allItems.indices.contains(index) ? NSMakeRect(0, layout.offsets[index], frame.width, allItems[index].height) : .zero
    }

    func rectOf(item: NewsRow) -> NSRect {
        index(of: item).map(rectOf(index:)) ?? .zero
    }

    func visibleRows(_ inset: CGFloat = 0) -> NSRange {
        layout.visible(from: documentOffset.y - inset, to: documentOffset.y + frame.height + inset)
    }

    func isVisible(_ item: NewsRow) -> Bool {
        index(of: item).map { NSLocationInRange($0, visibleRows()) } ?? false
    }

    func visibleItems(inset: CGFloat = 0) -> ArraySlice<NewsRow> {
        Range(visibleRows(inset)).map { allItems[$0] } ?? []
    }

    func enumerateVisibleItems(inset: CGFloat = 0, with f: (NewsRow) -> Bool) {
        for item in visibleItems(inset: inset) where !f(item) { return }
    }

    func visible() -> NewsFeedRows.Visible? {
        guard view != nil else { return nil }
        let inset = insets.top
        let viewport = CGRect(x: 0, y: documentOffset.y + inset, width: frame.width, height: max(0, frame.height - inset))
        let shown = visibleItems().map { item -> (item: NewsRow, frame: CGRect) in
            if let post = item as? NewsPostRowItem { rows.syncGalleryOffset(post) }
            return (item, rectOf(item: item))
        }
        return NewsFeedRows.Visible(viewport: viewport, rows: shown)
    }

    func addScroll(_ listener: @escaping () -> Void) { scrollListeners.append(listener) }
    func addVisibleRangeListener(_ listener: @escaping () -> Void) { rangeListeners.append(listener) }
    func setEdgeHandler(_ handler: @escaping (NewsListEdge) -> Void) { edgeHandler = handler }

    func addLiveScroll(started: @escaping () -> Void, ended: @escaping () -> Void) {
        liveStarted.append(started)
        liveEnded.append(ended)
        observeLiveScroll()
    }

    func scrollToTop(animated: Bool) { scroll(toDocumentY: -insets.top, animated: animated) }

    func scroll(toDocumentY y: CGFloat, animated: Bool) {
        noteProgrammaticScroll("scroll to \(Int(y))")
        guard let view else { return }
        view.updateNow()
        guard let scroll = feedScroll else { return }
        view.scroll(scroll, toOffset: y + insets.top, animated: animated)
    }

    func scroll(to target: NewsFeedScroll) {
        switch target {
        case .top: scrollToTop(animated: false)
        case let .bottom(id):
            guard let item = item(stableId: id) else { return }
            scroll(toDocumentY: rectOf(item: item).maxY - max(0, frame.height - insets.bottom), animated: false)
        case .keep, .saveVisible: break
        }
    }

    func noteHeightOfRow(_ index: Int) {
        guard item(at: index) != nil else { return }
        recomputeOffsets()
        republishRows()
    }

    func screenTop(stableId: AnyHashable) -> CGFloat? { layout.screenTop(stableId: stableId, documentOffset: documentOffset.y) }

    func modeAnchor(stableId: AnyHashable, line: CGFloat, shown: CGFloat = 0, keepsTop: Bool) -> NewsFeedModeAnchor? {
        layout.modeAnchor(stableId: stableId, line: line, shown: shown, keepsTop: keepsTop, documentOffset: documentOffset.y)
    }

    private func readingLineAnchor(_ view: LoomView, scroll: Element) -> LoomView.LoomScrollPosition? {
        guard let visible = view.scrollPosition(of: scroll) else { return nil }
        guard let list = newsLazyList(in: view, scroll: scroll), let first = view.runtime.lazyIndex(of: visible.key, in: list, hint: nil) else { return visible }
        let frame = NewsListFrame(height: scroll.frame.height, topInset: insets.top, bottomInset: insets.bottom)
        guard let (index, offset) = NewsListHold.readingRow(from: first, shownAt: visible.offset, offsets: list.rowOffsets, heights: list.rowHeightList, in: frame) else { return visible }
        let key: Value?
        if let slots = list.lazyRows, index < slots.count, let row = slots[index] {
            key = view.runtime.rowKey(of: row)
        } else if case let .record(record)? = publishedRecords.indices.contains(index) ? publishedRecords[index] : nil {
            key = record["key"]
        } else {
            key = nil
        }
        return key.map { LoomView.LoomScrollPosition(key: $0, offset: offset) } ?? visible
    }

    private func holdScrollPosition(revealing revealed: AnyHashable? = nil) -> LoomView.LoomScrollPosition? {
        guard let view, let held = feedScroll else { return nil }
        let anchor: LoomView.LoomScrollPosition?
        if let revealed, let item = item(stableId: revealed), let key = rows.key(of: item) {
            anchor = LoomView.LoomScrollPosition(key: .int(key), offset: insets.top)
        } else {
            anchor = readingLineAnchor(view, scroll: held)
        }
        if let anchor { view.setScrollPosition(anchor, in: held, updateImmediately: false) }
        return anchor
    }

    private func heldOffset(_ anchor: LoomView.LoomScrollPosition) -> CGFloat? {
        guard let row = anchor.key.asInt.flatMap(placedRow) else { return nil }
        return layout.scrollOffset(showing: row.top, at: anchor.offset, in: listFrame) - insets.top
    }

    private func releaseIfPlaced(_ anchor: LoomView.LoomScrollPosition) {
        guard let view, let held = feedScroll else { return }
        let key = anchor.key.asInt
        let placed = view.scrollPosition(of: held).flatMap { $0.key == anchor.key ? $0.offset : nil }
        if NewsListHold.ends(wanted: anchor.offset, placed: placed, rowTop: key.flatMap { rows.rowTop(key: $0) }, isGone: key.map { rows.row(forKey: $0) == nil } ?? false,
                             scrollOffset: held.scrollOffset.y, maxOffset: held.contentSize.height - held.frame.height) {
            view.setScrollPosition(nil, in: held, updateImmediately: false)
        }
    }

    @discardableResult
    private func syncStickyAvatars(holding anchor: LoomView.LoomScrollPosition?) -> Bool {
        heldDocumentOffset = anchor.flatMap(heldOffset)
        defer { heldDocumentOffset = nil }
        return syncStickyAvatars()
    }

    private func finishLayoutPass(anchor: LoomView.LoomScrollPosition?, afterMerge: Bool) {
        if documentOffset.y != lastOffset {
            didScroll()
        } else {
            if afterMerge { lastRange = visibleRows() }
            if anchor != nil { refreshStickyAvatars() }
        }
        watchPlacement()
        reportVisiblePlaceholders()
        if afterMerge { updatePrefetch() }
        scheduleFill()
    }

    func merge(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable? = nil) {
        if revealed == nil, !transition.changesRows, case .keep = transition.scroll { return }
        if revealed == nil, momentumMerges.holds(transition, moves: isMoving, touches: layout.touches(transition, shown: visibleRows())) {
            momentumMerges.add(transition, at: ProcessInfo.processInfo.systemUptime)
            NewsFeedTrace.log("\(scrollId) merge waits for the scroll to settle, \(momentumMerges.count) waiting")
            momentumTimer.scheduleIfIdle(after: 0.1)
            return
        }
        applyMerge(transition, revealing: revealed, label: "merge")
    }

    func mergeKeepingTop(_ transitions: [NewsFeedUpdate], line: CGFloat? = nil) {
        let changes = transitions.filter(\.changesRows)
        guard let last = changes.last else { return }
        if isParked || isRestoring || isUnloaded {
            changes.forEach { merge($0) }
            return
        }
        let preset = layout.anchor(through: changes, line: line, documentOffset: documentOffset.y, topInset: insets.top, key: rows.key(of:)).map {
            LoomView.LoomScrollPosition(key: .int($0.key), offset: $0.offset)
        }
        noteProgrammaticScroll("merge kept top")
        NewsFeedTrace.section("merge") { applyMergeNow(last, revealing: nil, label: "merge kept top \(changes.count)", preset: preset, applyingFirst: Array(changes.dropLast())) }
    }

    private var isMoving: Bool {
        if speed.hasMomentum(at: ProcessInfo.processInfo.systemUptime) || isTouchedRecently { return true }
        guard let view, let scroll = feedScroll, let content = view.scrollContentLayers(of: scroll).first else { return false }
        return content.animation(forKey: LoomView.glideAnimationKey) != nil
    }

    private var isTouchedRecently: Bool {
        guard let view, let scroll = feedScroll, view.isScrollTouched(scroll) else { return false }
        return momentumMerges.isTouched(scrolledAt: speed.sampledAt, at: ProcessInfo.processInfo.systemUptime)
    }

    private func applyMomentumMerges() {
        momentumMerges.take().forEach { applyMerge($0, revealing: nil, label: "merge after scroll") }
    }

    private func applyMerge(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable?, label: String) {
        if isParked {
            NewsFeedTrace.section("park") { park(transition) }
            return
        }
        if revealed == nil, NewsFeedTrace.section("headers", { patchHeaders(transition) }) { return }
        NewsFeedTrace.section("merge") { applyMergeNow(transition, revealing: revealed, label: label) }
    }

    private func patchHeaders(_ transition: NewsFeedUpdate) -> Bool {
        guard headersOnly, !isUnloaded, !isTornDown else { return false }
        guard transition.changesRows else { return true }
        if isRestoring { clearRestoreState(releaseHold: true) }
        let patched = rows.patchHeaderStubs(count: allItems.count, deleted: transition.deleted, inserted: transition.inserted, updated: transition.updated)
        layout.apply(transition)
        recomputeOffsets()
        let records = patched ?? NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) }
        publishKeys(records, onlyIfChanged: true, traced: false)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("\(scrollId) headers \(patched == nil ? "rebuilt" : "patched") deleted \(transition.deleted.count) inserted \(transition.inserted.count) updated \(transition.updated.count) rows \(allItems.count)")
        }
        return true
    }

    private func park(_ transition: NewsFeedUpdate) {
        parked.add(transition.scroll, rows: layout, documentOffset: documentOffset.y, topInset: insets.top)
        layout.apply(transition)
        recomputeOffsets()
        guard !parkedApplyScheduled else { return }
        parkedApplyScheduled = true
        NewsIdlePasses.run("\(scrollId).parked", [{ [weak self] in
            guard let self else { return }
            self.parkedApplyScheduled = false
            guard self.isParked, self.parked.count > 0, !self.isTornDown, !self.isUnloaded, !self.isRestoring || self.headersOnly else { return }
            NewsFeedTrace.section("parked.idle") { self.applyParked() }
        }])
    }

    private func applyParked() {
        if headersOnly, !isUnloaded, !isTornDown {
            if isRestoring { clearRestoreState(releaseHold: true) }
            clearParkedState()
            let records = NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) }
            recomputeOffsets()
            publishKeys(records, onlyIfChanged: true)
            return
        }
        let (count, landing, saved) = parked.take()
        let anchor: LoomView.LoomScrollPosition? = saved.flatMap { saved in
            item(stableId: saved.stableId).flatMap { rows.key(of: $0) }.map { LoomView.LoomScrollPosition(key: .int($0), offset: saved.offset) }
        }
        clearParkedState()
        rows.eagerBudget = 0
        NewsFeedTrace.section("merge") {
            applyMergeNow(NewsFeedUpdate(deleted: [], inserted: [], updated: [], scroll: landing), revealing: nil, label: "wake parked \(count)", preset: anchor)
        }
        rows.eagerBudget = NewsFeedRows.recordBudget
        pacing.settlesAt = ProcessInfo.processInfo.systemUptime + Self.settleAfterWake
    }

    private static func restoresPanelPosts(_ changes: [NewsFeedUpdate], items: [NewsRow]) -> Bool {
        let panels = Set(changes.flatMap(\.deleted).compactMap { $0 < items.count ? (items[$0] as? NewsPostFeedbackRowItem)?.post.identity : nil })
        guard !panels.isEmpty else { return false }
        return changes.contains { $0.inserted.contains { ($0.1 as? NewsPostRowItem).map { panels.contains($0.post.identity) } ?? false } }
    }

    private func applyMergeNow(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable?, label: String, preset: LoomView.LoomScrollPosition? = nil, applyingFirst earlier: [NewsFeedUpdate] = []) {
        jumpProbe?.begin("\(label) \(transition.scroll)")
        let absorbing = absorbsScrollShift
        absorbsScrollShift = true
        defer {
            absorbsScrollShift = absorbing
            jumpProbe?.end()
        }
        let changes = earlier + [transition]
        if jumpProbe != nil { noteMergeForJumps(changes, preset: preset) }
        var anchor: LoomView.LoomScrollPosition?
        let offsetBefore = documentOffset.y
        if isRestoring || isUnloaded {
            NewsFeedTrace.log("\(scrollId) unload restore live landed rows \(transition.inserted.count) held \(restoreHeld)")
            noteProgrammaticScroll("restore landing")
        }
        let restoresPosts = Self.restoresPanelPosts(changes, items: allItems)
        let releasesRestoreHold = restoreHeld
        let reading = isRestoring ? restoreReading : nil
        restoreReading = nil
        isUnloaded = false
        clearRestoreState()
        NewsFeedTrace.section("hold") {
            if let reading, let view, let held = feedScroll,
               let row = (transition.inserted + transition.updated).first(where: { $0.1.stableId == reading.stableId })?.1 ?? item(stableId: reading.stableId),
               let key = rows.key(of: row) {
                anchor = LoomView.LoomScrollPosition(key: .int(key), offset: reading.top(height: row.height))
                view.setScrollPosition(anchor, in: held, updateImmediately: false)
            } else if let preset, let view, let held = feedScroll {
                anchor = preset
                view.setScrollPosition(preset, in: held, updateImmediately: false)
            } else if revealed != nil || (NewsListHold.holds(transition.scroll, scrollOffset: documentOffset.y + insets.top) && layout.changesHeights(transition)) {
                anchor = holdScrollPosition(revealing: revealed)
            }
        }
        if let anchor, NewsFeedTrace.enabled { noteProgrammaticScroll("\(label) anchor \(anchor.key) \(anchor.offset)") }
        NewsFeedTrace.section("structure") {
            changes.forEach { layout.apply($0) }
            updateFillingRows(remeasure: false)
        }
        let items = allItems
        let measureWidth = frame.width
        let remeasured = changes.reduce(0) { total, change in total + (change.inserted + change.updated).reduce(0) { $0 + ($1.1.width != measureWidth ? 1 : 0) } }
        let rowsStarted = ProcessInfo.processInfo.systemUptime
        NewsFeedTrace.section("range") { setReach(top: landingTop(transition.scroll, anchor: anchor)) }
        let records = NewsFeedTrace.section("records") { rows.update(items, width: frame.width) }
        relieveAllocatorAfterRelease()
        publishedWidth = frame.width
        recomputeOffsets()
        publishKeys(records, onlyIfChanged: headersOnly)
        NewsFeedTrace.section("sticky") { syncStickyAvatars(holding: anchor) }
        let layoutStarted = ProcessInfo.processInfo.systemUptime
        if restoresPosts { NewsFeedTrace.log("\(scrollId) merge restores a hidden post: no appear fade") }
        NewsFeedTrace.section("layout") { view?.updateNow(quietAppears: restoresPosts) }
        let layoutEnded = ProcessInfo.processInfo.systemUptime
        NewsFeedTrace.section("land") {
            observeLiveScroll()
            if let anchor {
                releaseIfPlaced(anchor)
            } else {
                if releasesRestoreHold, let view, let held = feedScroll { view.setScrollPosition(nil, in: held, updateImmediately: false) }
                scroll(to: transition.scroll)
            }
        }
        NewsFeedTrace.log("\(label) \(scrollId)\(headersOnly ? " header list" : "") \(transition.scroll) deleted \(transition.deleted.count) inserted \(transition.inserted.count) updated \(transition.updated.count) anchor \(anchor.map { "\($0.key) \($0.offset)" } ?? "none") offset \(offsetBefore) -> \(documentOffset.y) rows \(allItems.count) remeasured \(remeasured) records \(NewsFeedTrace.ms(from: rowsStarted, to: layoutStarted, digits: 2)) ms layout \(NewsFeedTrace.ms(from: layoutStarted, to: layoutEnded, digits: 2)) ms")
        finishLayoutPass(anchor: anchor, afterMerge: true)
    }

    private func noteMergeForJumps(_ changes: [NewsFeedUpdate], preset: LoomView.LoomScrollPosition?) {
        let first = visibleRows().location
        let shown = first == NSNotFound ? 0 : first
        let parts = changes.map { change in
            let delAbove = change.deleted.filter { $0 < shown && $0 < allItems.count }.map { "\(allItems[$0].stableId) \(Int(allItems[$0].height))" }
            let insAbove = change.inserted.filter { $0.0 <= shown }.map { "\($0.1.stableId) \(Int($0.1.height))" }
            let resized = change.updated.filter { $0.0 < allItems.count && abs(allItems[$0.0].height - $0.1.height) > 0.5 }.map { "\($0.0 < shown ? "above " : "")\($0.1.stableId) \(Int(allItems[$0.0].height))->\(Int($0.1.height))" }
            return "del \(change.deleted.count) ins \(change.inserted.count) upd \(change.updated.count)\(delAbove.isEmpty ? "" : " deleted above [\(delAbove.prefix(4).joined(separator: ", "))]")\(insAbove.isEmpty ? "" : " inserted above [\(insAbove.prefix(4).joined(separator: ", "))]")\(resized.isEmpty ? "" : " resized [\(resized.prefix(4).joined(separator: ", "))]")"
        }
        newsJumpNote("\(scrollId) merge first shown \(shown) \(preset.map { "preset \($0.key) \(Int($0.offset)) " } ?? "")\(parts.joined(separator: " | "))")
    }

    func switchMode(_ transition: NewsFeedUpdate, anchor: NewsFeedModeAnchor?) {
        applyMomentumMerges()
        guard !isParked, !isRestoring, !isUnloaded, let view, let scroll = feedScroll, frame.height > 0, layout.isPlaced,
              transition.onlyUpdates else {
            merge(transition)
            return
        }
        jumpProbe?.begin("mode switch")
        defer { jumpProbe?.end() }
        let started = ProcessInfo.processInfo.systemUptime
        let offsetBefore = documentOffset.y
        let modeSwitch = NewsModeSwitch(layout, documentOffset: offsetBefore)
        rows.beginModeSwitch()
        NewsFeedTrace.section("structure") {
            layout.apply(transition)
            updateFillingRows(remeasure: false)
        }
        let (kept, top, range) = modeSwitch.landing(layout, anchor: anchor, in: listFrame, key: rows.key(of:))
        let position = kept.map { LoomView.LoomScrollPosition(key: .int($0.key), offset: $0.offset) }
        setReach(top: top, showing: range)
        let built = rows.recordsBuilt
        let recordsStarted = ProcessInfo.processInfo.systemUptime
        rows.eagerBudget = 0
        switchRange = range
        let records = NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) }
        let recordsMs = (ProcessInfo.processInfo.systemUptime - recordsStarted) * 1000
        let layersBefore = view.metrics.createdLayers
        publishedWidth = frame.width
        recomputeOffsets()
        publishKeys(records)
        NewsFeedTrace.section("sticky") { syncStickyAvatars(holding: position) }
        switchRange = nil
        rows.eagerBudget = NewsFeedRows.recordBudget
        if let position { view.anchorNextUpdate(position, in: scroll) }
        shiftingProgrammatically = true
        NewsFeedTrace.section("layout") { view.updateNow(movingRows: NewsMorphMotion.modeDuration) }
        shiftingProgrammatically = false
        absorbProgrammaticShift()
        pacing.settle(until: ProcessInfo.processInfo.systemUptime + NewsMorphMotion.modeDuration)
        lastEvictionTop = documentOffset.y + insets.top
        let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let metrics = view.metrics
        lastModeSwitch = (elapsed, rows.recordsBuilt - built, documentOffset.y - offsetBefore, ProcessInfo.processInfo.systemUptime, recordsMs, metrics.lastFlush, metrics.lastLayout, metrics.lastRender, metrics.createdLayers - layersBefore)
        NewsFeedTrace.log("\(scrollId) mode switch rows \(allItems.count) built \(rows.recordsBuilt - built) anchor \(position.map { "\($0.key) \($0.offset)" } ?? "none") offset \(offsetBefore) -> \(documentOffset.y) \(String(format: "%.2f", elapsed)) ms")
        lastRange = visibleRows()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scrolledNow(sampling: false)
            self.watchPlacement()
            self.reportVisiblePlaceholders()
        }
    }

    @discardableResult
    private func updateFillingRows(remeasure: Bool = true) -> Bool {
        var y: CGFloat = 0
        var hasSkeleton = false
        for item in allItems {
            if let shimmer = item as? NewsShimmerRowItem {
                hasSkeleton = true
                if shimmer.fills {
                    shimmer.hostedRemainingHeight = max(0, (frame.height > 0 ? frame.height : shimmer.initialSize.height) - insets.top - y)
                }
            }
            y += item.height
        }
        recomputeOffsets()
        guard remeasure, hasSkeleton || publishedWidth != frame.width else { return false }
        _ = applyRows()
        syncStickyAvatars()
        return true
    }

    private func correctHeightDrift() {
        guard rows.takeHeightChange() else {
            newsJumpNote("\(scrollId) offsets skip")
            return
        }
        recomputeOffsets()
        NewsFeedTrace.log("\(scrollId) height drift corrected")
    }

    private func syncOffsetsIfNeeded() {
        if layout.isPlaced { correctHeightDrift() } else { recomputeOffsets() }
    }

    private func recomputeOffsets() {
        _ = rows.takeHeightChange()
        if layout.place() {
            newsJumpNote("\(scrollId) offsets changed total \(Int(layout.totalHeight))")
        }
    }

    func layoutChanged() {
        jumpProbe?.begin("resize \(Int(frame.width))x\(Int(frame.height))")
        defer { jumpProbe?.end() }
        updateFillingRows()
        DispatchQueue.main.async { [weak self] in self?.recomputeOffsets() }
    }

    func remeasureOffscreenRows() {
        jumpProbe?.begin("remeasure")
        defer { jumpProbe?.end() }
        let anchor = holdScrollPosition()
        updateFillingRows(remeasure: false)
        let rowsChanged = applyRows()
        if syncStickyAvatars(holding: anchor) || rowsChanged || anchor != nil { view?.updateNow() }
        if let anchor { releaseIfPlaced(anchor) }
        finishLayoutPass(anchor: anchor, afterMerge: false)
    }

    private func didScroll() {
        jumpProbe?.scrollStep(applying: view?.isApplyingScroll ?? false)
        NewsFeedTrace.section("scroll") { scrolledNow() }
        jumpProbe?.scrollWorkEnded()
    }

    func realize(documentRange: Range<CGFloat>) {
        guard count > 0, layout.isPlaced else { return }
        let wanted = allItems[layout.range(from: documentRange.lowerBound, to: documentRange.upperBound)].compactMap { $0 is NewsPostRowItem ? rows.key(of: $0) : nil }
        guard !wanted.isEmpty else { return }
        realize(keys: wanted, reason: "realize")
    }

    private func realize(keys wanted: [Int], reason: String, coalesced: Bool = false) {
        jumpProbe?.begin("realize \(reason) \(wanted.count)")
        defer { jumpProbe?.end() }
        NewsFeedTrace.section("payload") { rows.attachPayloadsOnMain(wanted, reason: reason) }
        let realized: [Value]? = NewsFeedTrace.section("realize") { rows.fill(priority: wanted, budget: .greatestFiniteMagnitude) }
        correctHeightDrift()
        guard let realized else { return }
        publishKeys(realized)
        if coalesced { NewsViewUpdates.shared.request(view) } else { NewsFeedTrace.section("layout") { view?.updateNow() } }
    }

    private func forEachVisibleLazyRow(margin: CGFloat = 0, _ body: (Element?, CGFloat) -> Void) -> LoomView? {
        guard let view, let scroll = feedScroll, let list = newsLazyList(in: view, scroll: scroll), let slots = list.lazyRows else { return nil }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        let count = min(offsets.count, slots.count, heights.count)
        let parent = list.layoutParent?.frame.minY ?? 0
        let top = scroll.scrollOffset.y - margin
        let bottom = scroll.scrollOffset.y + scroll.frame.height + margin
        for index in 0 ..< count {
            let rowTop = offsets[index] + parent
            guard rowTop < bottom, rowTop + heights[index] > top, heights[index] > 0.5 else { continue }
            body(slots[index], heights[index])
        }
        return view
    }

    @discardableResult
    func realizeLandedStubs() -> (stubs: Int, stale: Int) {
        jumpProbe?.begin("landed stubs")
        defer { jumpProbe?.end() }
        let stubbed = rows.stubbedKeys
        var stubs: [Int] = []
        var stale: [Int] = []
        guard let view = forEachVisibleLazyRow(margin: (feedScroll?.frame.height ?? 0) / 2, { row, _ in
            guard let row, let key = NewsFeedRows.rowKey(elementId: row.style.id) else { return }
            if stubbed.contains(key) {
                stubs.append(key)
            } else if row.children.isEmpty, rows.row(forKey: key) is NewsPostRowItem {
                stale.append(key)
            }
        }) else { return (0, 0) }
        if !stubs.isEmpty { realize(keys: stubs, reason: "visible stubs") }
        if !stale.isEmpty, let refreshed = rows.refresh(keys: stale) {
            publishKeys(refreshed, traced: false)
            view.updateNow()
        }
        return (stubs.count, stale.count)
    }

    func laidOutTop(index: Int) -> CGFloat? {
        guard allItems.indices.contains(index), let view, let scroll = feedScroll, let key = rows.key(of: allItems[index]),
              let list = newsLazyList(in: view, scroll: scroll), let row = view.runtime.lazyIndex(of: .int(key), in: list, hint: index),
              row < list.rowOffsets.count else { return nil }
        return list.rowOffsets[row] + (list.layoutParent?.frame.minY ?? 0)
    }

    func unrealizedVisibleRows() -> Int {
        var missing = 0
        _ = forEachVisibleLazyRow { row, _ in if row == nil { missing += 1 } }
        return missing
    }

    @discardableResult
    func renderUnrenderedVisibleRows() -> Int {
        var repaired = 0
        let view = forEachVisibleLazyRow { row, _ in
            guard let row, !Self.hasRender(row) else { return }
            row.invalidateLayout()
            repaired += 1
        }
        if repaired > 0 { view?.updateNow() }
        return repaired
    }

    private static func hasRender(_ element: Element) -> Bool {
        element.renderObject != nil || element.children.contains(where: hasRender)
    }

    private func realizeVisibleStubs() {
        let height = frame.height
        let stubbed = rows.stubbedKeys
        guard !headersOnly, !stubbed.isEmpty, height > 0, count > 0, layout.isPlaced else { return }
        let top = documentOffset.y + insets.top
        var visible: [Int] = []
        for item in allItems[layout.range(from: top - insets.top, to: top + height + insets.top)] {
            if let key = rows.key(of: item), stubbed.contains(key) { visible.append(key) }
        }
        guard !visible.isEmpty else { return }
        realize(keys: visible, reason: "visible", coalesced: true)
    }

    func holdWork(until time: CFTimeInterval) {
        pacing.settle(until: time)
        holdTimer.extend(until: pacing.settlesAt)
    }

    private var isHoldingWork: Bool { holdTimer.isArmed && ProcessInfo.processInfo.systemUptime < pacing.settlesAt }

    private func absorbProgrammaticShift() {
        speed.shift(by: documentOffset.y - lastOffset)
        lastOffset = documentOffset.y
    }

    private func scrolledNow(sampling: Bool = true) {
        if shiftingProgrammatically {
            absorbProgrammaticShift()
            return
        }
        if sampling {
            let offset = documentOffset.y
            if absorbsScrollShift { speed.shift(by: offset - lastOffset) } else { speed.sample(offset, at: ProcessInfo.processInfo.systemUptime) }
        }
        if isHoldingWork {
            syncOffsetsIfNeeded()
            lastOffset = documentOffset.y
            return
        }
        evictionTimer.push(delay: Self.evictIdle)
        rows.reach.leadsDown = currentVelocity >= 0
        realizeVisibleStubs()
        reportVisiblePlaceholders()
        scheduleFill()
        syncOffsetsIfNeeded()
        updatePrefetch()
        refreshStickyAvatars()
        observeLiveScroll()
        scrollListeners.forEach { $0() }
        let range = visibleRows()
        if !NSEqualRanges(range, lastRange) {
            lastRange = range
            rangeListeners.forEach { $0() }
        }
        let offset = documentOffset.y
        if abs(offset - lastOffset) > frame.height * 2, !shiftingProgrammatically, !isHoldingWork, count > 0 {
            let now = ProcessInfo.processInfo.systemUptime
            let programmatic = scrollReason.flatMap { now - $0.at < 1 ? $0 : nil }
            var reason = programmatic?.reason ?? "unknown"
            if now < userScrollUntil, programmatic.map({ $0.at < userScrollStarted }) ?? true {
                reason = "user scroll"
            } else if let switched = lastModeSwitch, now - switched.at < 0.5, let scroll = feedScroll {
                reason = "after a mode switch, model content \(Int(insets.top + layout.totalHeight + insets.bottom)) laid out \(Int(scroll.contentSize.height))"
            }
            NewsFeedTrace.log("\(scrollId)\(headersOnly ? " header list" : "") offset moved \(Int(lastOffset)) -> \(Int(offset)) without a switch or jump, last programmatic scroll: \(reason)")
            if reason == "unknown", !loggedUnknownMove {
                loggedUnknownMove = true
                NewsFeedTrace.log("\(scrollId) unknown move stack: \(Thread.callStackSymbols.dropFirst().prefix(16).joined(separator: " < "))")
            }
        }
        let previous = lastOffset
        lastOffset = offset
        guard let edgeHandler, let edge = edges.reached(from: previous, to: offset, shown: range, count: count, at: ProcessInfo.processInfo.systemUptime) else { return }
        edgeHandler(edge)
    }

    private func cancelRestoreHoldForUser() {
        guard restoreHeld, let view, let scroll = feedScroll else { return }
        restoreHeld = false
        view.setScrollPosition(nil, in: scroll, updateImmediately: false)
        NewsFeedTrace.log("\(scrollId) unload restore hold cancelled by user at \(scroll.scrollOffset.y)")
    }

    private func observeLiveScroll() {
        guard !liveStarted.isEmpty || restoreHeld, let view, liveObserver?.view !== view else { return }
        if let liveObserver { liveObserver.view.removeLiveScrollObserver(liveObserver.id) }
        let id = view.addLiveScrollObserver { [weak self] element, started in
            guard let self, element.style.id == self.scrollId else { return }
            if started {
                self.userScrollUntil = .infinity
                self.userScrollStarted = ProcessInfo.processInfo.systemUptime
                self.cancelRestoreHoldForUser()
                self.liveStarted.forEach { $0() }
            } else {
                self.userScrollUntil = ProcessInfo.processInfo.systemUptime + Self.userMomentumWindow
                self.liveEnded.forEach { $0() }
            }
        }
        liveObserver = (view, id)
    }
}

func newsIsInsideLayout(_ element: Element, _ ancestor: Element) -> Bool {
    var current = element.layoutParent
    while let candidate = current {
        if candidate === ancestor { return true }
        current = candidate.layoutParent
    }
    return false
}

func newsLazyList(in view: LoomView, scroll: Element) -> Element? {
    view.runtime.lazyForEaches.first { newsIsInsideLayout($0, scroll) }
}
