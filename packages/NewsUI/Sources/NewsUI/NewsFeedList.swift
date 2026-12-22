import QuartzCore
import LoomAppKit
import LoomCore
import LoomUI
import SwiftSignalKit

func newsAfter(_ seconds: Double, _ action: @escaping () -> Void) -> Disposable {
    (Signal<Void, NoError>.single(Void()) |> delay(seconds, queue: .mainQueue())).startStrict(next: { _ in action() })
}

final class NewsDeadlineTimer {
    private var work: DispatchWorkItem?
    private var due: CFTimeInterval = 0
    private var action: () -> Void

    init(_ action: @escaping () -> Void = {}) {
        self.action = action
    }

    var isArmed: Bool { work != nil }

    func schedule(after delay: Double) {
        cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.work = nil
            self?.action()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
    }

    func schedule(after delay: Double, _ action: @escaping () -> Void) {
        self.action = action
        schedule(after: delay)
    }

    func scheduleIfIdle(after delay: Double) {
        guard work == nil else { return }
        schedule(after: delay)
    }

    func extend(until deadline: CFTimeInterval) {
        due = max(due, deadline)
        guard work == nil else { return }
        armUntilDue()
    }

    func push(delay: Double) {
        due = ProcessInfo.processInfo.systemUptime + delay
        guard work == nil else { return }
        armUntilDue()
    }

    private func armUntilDue() {
        let remaining = due - ProcessInfo.processInfo.systemUptime
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.work = nil
            if self.due - ProcessInfo.processInfo.systemUptime > 0.001 {
                self.armUntilDue()
                return
            }
            self.action()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, remaining), execute: item)
    }

    func cancel() {
        work?.cancel()
        work = nil
        due = 0
    }

    deinit {
        work?.cancel()
    }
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
    enum Edge { case top, bottom }

    private static let placementWatchDuration: CFTimeInterval = 0.6
    private static let placementWatchInterval: Double = 1.0 / 60.0
    private static let settleAfterWake: CFTimeInterval = 0.05
    private static let frameInterval: CFTimeInterval = 1.0 / 60.0
    private static let idleShare: CFTimeInterval = 1.5
    private static let keepScreens: CGFloat = 2
    private static let evictScreens: CGFloat = 4
    private static let dormantScreens: CGFloat = 1
    private static let evictIdle: Double = 0.25
    private static let preparedKeep: CFTimeInterval = 10
    private static let teardownSlice = 20
    private static let userMomentumWindow: CFTimeInterval = 1.5
    private static let prefetchLead: CGFloat = 0.35
    private static let reliefDelay: Double = 1
    private static let fillInterval: Double = 1.0 / 60.0
    private static let velocityRest: CFTimeInterval = 0.12
    private static let momentumVelocity: CGFloat = 300
    private static let touchedMergeWait: CFTimeInterval = 3
    private static var teardownDelay: Double { NewsUnload.enabled ? NewsUnload.delay + NewsUnload.teardownMargin : 180 }
    private static let defersMomentumMerges = true

    let rows: NewsFeedRows
    let scrollId: String
    let surface: NewsLoomSurface
    let jumpProbe: NewsScrollJumpProbe?
    var insetsChanged: (() -> Void)?
    var onTeardown: (() -> Void)?
    var restoreReading: NewsFeedModeAnchor?

    private(set) var allItems: [NewsRow] = []
    private(set) var isDormant = false
    private(set) var isTornDown = false
    private(set) var isUnloaded = false
    private(set) var isRestoring = false
    private(set) var lastRepublishCost: CFTimeInterval = 0
    private(set) var fillStats: (passes: Int, fill: Double, layout: Double, maxFill: Double, maxLayout: Double) = (0, 0, 0, 0, 0)
    private(set) var republishCount = 0
    private(set) var lastModeSwitch: (ms: Double, built: Int, offsetDelta: CGFloat, at: CFTimeInterval, records: Double, flush: Double, layout: Double, render: Double, created: Int)?

    private var offsets: [CGFloat] = []
    private var totalHeight: CGFloat = 0
    private var indices: [AnyHashable: Int] = [:]
    private var keys: Value = .list([])
    private var publish: ((Value) -> Void)?
    private lazy var sticky = NewsStickyAvatarCoordinator(rows: rows)
    private var insets = NSEdgeInsets()
    private var scrollListeners: [() -> Void] = []
    private var rangeListeners: [() -> Void] = []
    private var edgeHandler: ((Edge) -> Void)?
    private var lastRange = NSMakeRange(NSNotFound, 0)
    private var lastOffset: CGFloat = 0
    private var lastEdgeTime: CFTimeInterval = 0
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
    private var lastRepublishEnd: CFTimeInterval = 0
    private var lastFillCost: CFTimeInterval = 0
    private var settleUntil: CFTimeInterval = 0
    private var parkedMerges = 0
    private var parkedLanding: NewsFeedScroll?
    private var parkedAnchor: (id: AnyHashable, offset: CGFloat)?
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
    private var scrollVelocity: CGFloat = 0
    private var lastScrollSample: (time: CFTimeInterval, offset: CGFloat)?
    private var reportedPlaceholders = Set<Int>()
    private var momentumMerges: [NewsFeedUpdate] = []
    private var momentumMergesQueued: CFTimeInterval = 0
    private var absorbsScrollShift = false
    private var layoutRevision = 0

    private lazy var evictionTimer = NewsDeadlineTimer { [weak self] in
        guard let self, !self.isParked, let last = self.lastEvictionTop, abs(self.documentOffset.y + self.insets.top - last) > self.frame.height else { return }
        self.republishRows()
    }
    private lazy var teardownTimer = NewsDeadlineTimer { [weak self] in self?.tearDown() }
    private lazy var reliefTimer: NewsDeadlineTimer = NewsDeadlineTimer { [weak self] in
        guard let self else { return }
        if let last = self.lastScrollSample, ProcessInfo.processInfo.systemUptime - last.time < Self.reliefDelay {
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
        guard let self, !self.momentumMerges.isEmpty else { return }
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
    var documentSize: NSSize { NSSize(width: frame.width, height: totalHeight) }
    var count: Int { allItems.count }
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
        parkedMerges = 0
        parkedLanding = nil
        parkedAnchor = nil
        republishPending = false
    }

    private func placedRow(key: Int) -> (item: NewsRow, top: CGFloat, bottom: CGFloat)? {
        guard let item = rows.row(forKey: key), let index = indices[item.stableId], index < offsets.count else { return nil }
        return (item, offsets[index], offsets[index] + item.height)
    }

    private func nearViewport(_ key: Int) -> Bool {
        guard let row = placedRow(key: key) else { return false }
        let height = frame.height
        let top = documentOffset.y + insets.top
        return row.top < top + height * 2 && row.bottom > top - height
    }

    private func keepRange(top: CGFloat) -> Range<CGFloat>? {
        let height = frame.height
        guard height > 0 else { return nil }
        let screens = isDormant ? Self.dormantScreens : Self.evictScreens
        let velocity = isDormant ? 0 : currentVelocity
        let lead = abs(velocity) * Self.prefetchLead
        let down = velocity >= 0
        return (top - height * screens - (down ? 0 : lead)) ..< (top + height * (1 + screens) + (down ? lead : 0))
    }

    private func scrollDistanceScore(rowTop: CGFloat, rowBottom: CGFloat, top: CGFloat, bottom: CGFloat, down: Bool) -> CGFloat {
        if rowBottom <= top { return down ? (top - rowBottom) * 4 : top - rowBottom }
        if rowTop >= bottom { return down ? rowTop - bottom : (rowTop - bottom) * 4 }
        return -1
    }

    private func trimDormant() {
        guard frame.height > 0, !allItems.isEmpty else { return }
        NewsFeedTrace.section("trim") {
            rows.keepRange = keepRange(top: documentOffset.y + insets.top)
            rows.headKeep = frame.height
            let records = rows.update(allItems, width: frame.width)
            relieveAllocatorAfterRelease()
            publishKeys(records, onlyIfChanged: true, traced: false)
        }
        NewsFeedTrace.log("\(scrollId) trimmed rows \(allItems.count) evicted \(rows.evictedCount)")
    }

    func setDormant(_ dormant: Bool) {
        guard dormant != isDormant else { return }
        isDormant = dormant
        NewsFeedTrace.log("\(scrollId) dormant \(dormant) pending \(republishPending) parked \(parkedMerges) placeholders \(rows.stubbedKeys.count)")
        if dormant {
            prefetcher.cancel()
            teardownTimer.schedule(after: Self.teardownDelay)
            if parkedMerges == 0, !republishPending { trimDormant() }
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
        if parkedMerges > 0 { applyParked() } else if republishPending { flushRepublish() } else { scheduleFill() }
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
        momentumMerges.removeAll()
        clearParkedState()
        if let liveObserver { liveObserver.view.removeLiveScrollObserver(liveObserver.id) }
        liveObserver = nil
        allItems = []
        offsets = []
        indices = [:]
        totalHeight = 0
        layoutRevision &+= 1
        keys = .list([])
        lastRange = NSMakeRange(NSNotFound, 0)
        lastOffset = 0
        heldDocumentOffset = nil
        placedViewportTop = nil
        reportedPlaceholders = []
        lastScrollSample = nil
        scrollVelocity = 0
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

    func firstRow(endingAfter y: CGFloat) -> Int {
        newsPartitionIndex(count: min(offsets.count, allItems.count)) { offsets[$0] + allItems[$0].height <= y }
    }

    private func rowRange(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        let start = firstRow(endingAfter: top)
        var end = start
        while end < allItems.count, offsets[end] < bottom { end += 1 }
        return start ..< end
    }

    private func updatePrefetch() {
        let height = frame.height
        guard !isDormant, !headersOnly, view?.window != nil, height > 0, !allItems.isEmpty, offsets.count == allItems.count else {
            prefetcher.cancel()
            return
        }
        let velocity = currentVelocity
        let lead = abs(velocity) * Self.prefetchLead
        let down = velocity >= 0
        let top = documentOffset.y + insets.top
        let bottom = top + height
        let bandTop = top - height * Self.keepScreens - (down ? 0 : lead)
        let bandBottom = bottom + height * Self.keepScreens + (down ? lead : 0)
        var candidates: [(row: NewsRow, score: CGFloat)] = []
        for index in rowRange(from: bandTop, to: bandBottom) {
            let item = allItems[index]
            if let post = item as? NewsPostRowItem, !post.hasPayload {
                candidates.append((item, scrollDistanceScore(rowTop: offsets[index], rowBottom: offsets[index] + item.height, top: top, bottom: bottom, down: down)))
            }
        }
        candidates.sort { $0.score < $1.score }
        prefetcher.request(candidates.isEmpty ? [] : rows.payloadJobs(candidates.map(\.row)))
    }

    func prefetchPayloads(documentRange: Range<CGFloat>) {
        guard !isDormant, !headersOnly, !allItems.isEmpty, offsets.count == allItems.count else { return }
        var candidates: [NewsRow] = []
        for item in allItems[rowRange(from: documentRange.lowerBound, to: documentRange.upperBound)] {
            if let post = item as? NewsPostRowItem, !post.hasPayload { candidates.append(post) }
        }
        rows.preparedRange = (documentRange, ProcessInfo.processInfo.systemUptime + Self.preparedKeep)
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
        let wait = max(lastRepublishEnd + max(Self.frameInterval, lastRepublishCost * Self.idleShare), settleUntil) - ProcessInfo.processInfo.systemUptime
        republishTimer.scheduleIfIdle(after: wait)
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
        lastRepublishEnd = ProcessInfo.processInfo.systemUptime
        lastRepublishCost = lastRepublishEnd - started
    }

    private func sampleVelocity() {
        let now = ProcessInfo.processInfo.systemUptime
        let offset = documentOffset.y
        if let last = lastScrollSample, now > last.time {
            let instant = (offset - last.offset) / CGFloat(now - last.time)
            scrollVelocity = now - last.time > Self.velocityRest ? instant : scrollVelocity * 0.5 + instant * 0.5
        }
        lastScrollSample = (now, offset)
    }

    private var currentVelocity: CGFloat {
        guard let last = lastScrollSample, ProcessInfo.processInfo.systemUptime - last.time < Self.velocityRest else { return 0 }
        return scrollVelocity
    }

    private func fillPriority() -> [Int] {
        let stubbed = rows.stubbedKeys
        let lazy = rows.lazyKeys
        guard !stubbed.isEmpty || !lazy.isEmpty else { return [] }
        let height = max(frame.height, 1)
        let top = documentOffset.y + insets.top
        let bottom = top + height
        let down = currentVelocity >= 0
        var scored: [(key: Int, score: CGFloat)] = []
        scored.reserveCapacity(stubbed.count)
        for key in lazy {
            guard let row = placedRow(key: key), row.bottom > top - height, row.top < bottom + height else { continue }
            scored.append((key, max(-1, down ? row.top - bottom : top - row.bottom)))
        }
        for key in stubbed {
            guard let row = placedRow(key: key), row.bottom > top - height * Self.keepScreens, row.top < bottom + height * Self.keepScreens else { continue }
            if let post = row.item as? NewsPostRowItem, !post.hasPayload { continue }
            scored.append((key, scrollDistanceScore(rowTop: row.top, rowBottom: row.bottom, top: top, bottom: bottom, down: down)))
        }
        scored.sort { $0.score < $1.score }
        return scored.map(\.key)
    }

    private func scheduleFill() {
        guard !isParked, !headersOnly, !rows.stubbedKeys.isEmpty || !rows.lazyKeys.isEmpty else { return }
        fillTimer.scheduleIfIdle(after: max(Self.fillInterval, lastFillCost * Self.idleShare, settleUntil - ProcessInfo.processInfo.systemUptime))
    }

    private func runFill() {
        let priority = fillPriority()
        guard !priority.isEmpty else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let urgent = nearViewport(priority[0])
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
        lastFillCost = ended - started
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

    private func currentBuildRange() -> Range<CGFloat>? {
        guard frame.height > 0 else { return nil }
        let top = layoutDocumentY + insets.top
        return (top - frame.height / 2) ..< (top + frame.height * 1.5)
    }

    private func currentViewportRange() -> Range<CGFloat>? {
        guard frame.height > 0 else { return nil }
        let top = layoutDocumentY + insets.top
        return top ..< top + frame.height
    }

    private func mergeBuildRange(items: [NewsRow], scroll: NewsFeedScroll, anchor: LoomView.LoomScrollPosition?) -> Range<CGFloat>? {
        let height = frame.height
        guard height > 0 else { return nil }
        var top = documentOffset.y + insets.top
        if let anchor, let key = anchor.key.asInt, let row = rows.row(forKey: key), let index = items.firstIndex(where: { $0.stableId == row.stableId }) {
            top = items.prefix(index).reduce(0) { $0 + $1.height } - anchor.offset + insets.top
        } else {
            switch scroll {
            case .top: top = 0
            case let .bottom(id):
                if let index = items.firstIndex(where: { $0.stableId == id }) {
                    top = items.prefix(index + 1).reduce(0) { $0 + $1.height } - height + insets.top
                }
            case .keep, .saveVisible: break
            }
        }
        return (top - height / 2) ..< (top + height * 1.5)
    }

    private func applyRows() -> Bool {
        if isParked {
            republishPending = true
            return false
        }
        guard !isRestoring, !isUnloaded else { return false }
        rows.buildRange = switchRange ?? currentBuildRange()
        rows.viewportRange = switchRange ?? currentViewportRange()
        rows.keepRange = keepRange(top: layoutDocumentY + insets.top)
        rows.headKeep = frame.height
        lastEvictionTop = layoutDocumentY + insets.top
        let records = NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) }
        newsJumpNote("\(scrollId) records keep \(rows.keepRange.map { "\(Int($0.lowerBound))..<\(Int($0.upperBound))" } ?? "-") evicted \(rows.evictedCount) stubbed \(rows.stubbedKeys.count)")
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
        return sticky.update(items: allItems, revision: layoutRevision, itemById: { [weak self] id in self?.item(stableId: id) }, viewportTop: viewportTop, viewportInset: insets.top, viewportHeight: frame.height, rebuildsOverlay: rebuildsOverlay)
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
        let sorted = Set(stableIds.compactMap { item(stableId: $0)?.index }).sorted()
        let visibleHeight = frame.height
        var runs: [[Int]] = []
        for index in sorted where landing || rectOf(index: index).minY < visibleHeight {
            if let last = runs.last?.last, last + 1 == index { runs[runs.count - 1].append(index) } else { runs.append([index]) }
        }
        rows.markFresh(runs.map { $0.compactMap { item(at: $0) } }, now: ProcessInfo.processInfo.systemUptime, delay: delay, stagger: stagger, landing: landing)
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
    func item(stableId: AnyHashable) -> NewsRow? { indices[stableId].map { allItems[$0] } }
    var shimmer: NewsShimmerRowItem? { item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem }
    func index(of item: NewsRow) -> Int? { indices[item.stableId].flatMap { allItems[$0] === item ? $0 : nil } }

    func rectOf(index: Int) -> NSRect {
        allItems.indices.contains(index) ? NSMakeRect(0, offsets[index], frame.width, allItems[index].height) : .zero
    }

    func rectOf(item: NewsRow) -> NSRect {
        index(of: item).map(rectOf(index:)) ?? .zero
    }

    func visibleRows(_ inset: CGFloat = 0) -> NSRange {
        guard !allItems.isEmpty, offsets.count == allItems.count else { return NSMakeRange(NSNotFound, 0) }
        let shown = rowRange(from: documentOffset.y - inset, to: documentOffset.y + frame.height + inset)
        return shown.isEmpty ? NSMakeRange(NSNotFound, 0) : NSRange(shown)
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
    func setEdgeHandler(_ handler: @escaping (Edge) -> Void) { edgeHandler = handler }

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

    private func holdsVisibleRows(_ scroll: NewsFeedScroll) -> Bool {
        switch scroll {
        case .saveVisible: return true
        case .keep: return documentOffset.y + insets.top > 0.5
        case .top, .bottom: return false
        }
    }

    func screenTop(stableId: AnyHashable) -> CGFloat? {
        guard let index = indices[stableId], index < offsets.count else { return nil }
        return offsets[index] - documentOffset.y
    }

    func modeAnchor(stableId: AnyHashable, line: CGFloat, shown: CGFloat = 0, keepsTop: Bool) -> NewsFeedModeAnchor? {
        guard let top = screenTop(stableId: stableId), let item = item(stableId: stableId) else { return nil }
        return NewsFeedModeAnchor(stableId: stableId, screenTop: keepsTop ? top : nil, line: line + shown, fraction: min(1, max(0, (line + shown - top) / max(1, item.height))))
    }

    private func readingLineAnchor(_ view: LoomView, scroll: Element) -> LoomView.LoomScrollPosition? {
        guard let visible = view.scrollPosition(of: scroll) else { return nil }
        guard let list = newsLazyList(in: view, scroll: scroll), let first = view.runtime.lazyIndex(of: visible.key, in: list, hint: nil) else { return visible }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        guard first < offsets.count, offsets.count == heights.count else { return visible }
        let line = insets.top + max(0, scroll.frame.height - insets.top) / 3
        var index = first
        while index + 1 < offsets.count, visible.offset + offsets[index] - offsets[first] + heights[index] <= line { index += 1 }
        guard index != first else { return visible }
        let key: Value?
        if let slots = list.lazyRows, index < slots.count, let row = slots[index] {
            key = view.runtime.rowKey(of: row)
        } else if case let .record(record)? = publishedRecords.indices.contains(index) ? publishedRecords[index] : nil {
            key = record["key"]
        } else {
            key = nil
        }
        return key.map { LoomView.LoomScrollPosition(key: $0, offset: visible.offset + offsets[index] - offsets[first]) } ?? visible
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

    private func topVisibleItem() -> NewsRow? {
        let line = documentOffset.y + insets.top
        return allItems.enumerated().first { $0.offset < offsets.count && offsets[$0.offset] + $0.element.height > line + 0.5 }?.element
    }

    private func heldOffset(_ anchor: LoomView.LoomScrollPosition) -> CGFloat? {
        guard let row = anchor.key.asInt.flatMap(placedRow) else { return nil }
        let maxOffset = max(0, insets.top + totalHeight + insets.bottom - frame.height) - insets.top
        return min(max(row.top - anchor.offset, -insets.top), maxOffset)
    }

    private func releaseIfPlaced(_ anchor: LoomView.LoomScrollPosition) {
        guard let view, let held = feedScroll else { return }
        let maxOffset = held.contentSize.height - held.frame.height
        let pinnedToEnd = maxOffset > 0 && held.scrollOffset.y >= maxOffset - 0.5
        let key = anchor.key.asInt
        let gone = key.map { rows.row(forKey: $0) == nil } ?? false
        let placed = view.scrollPosition(of: held).map { $0.key == anchor.key && abs($0.offset - anchor.offset) < 0.5 } ?? false
        let nearTop = key.flatMap { rows.rowTop(key: $0) }.map { abs($0 - anchor.offset) < 1 } ?? false
        if placed || nearTop || gone || pinnedToEnd {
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
        if Self.defersMomentumMerges, revealed == nil, transition.scroll.keepsPosition, !momentumMerges.isEmpty || (isMoving && touchesShownRows(transition)) {
            if momentumMerges.isEmpty { momentumMergesQueued = ProcessInfo.processInfo.systemUptime }
            momentumMerges.append(transition)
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
        var preset: LoomView.LoomScrollPosition?
        if documentOffset.y > 0.5, let line, let index = offsets.indices.first(where: { $0 < allItems.count && offsets[$0] + allItems[$0].height > documentOffset.y + line }),
           let key = rows.key(of: allItems[index]), !changes.contains(where: { $0.deleted.contains(index) }) {
            let item = allItems[index]
            let fraction = min(1, max(0, (line - (offsets[index] - documentOffset.y)) / max(1, item.height)))
            let height = changes.flatMap(\.updated).last(where: { $0.1.stableId == item.stableId })?.1.height ?? item.height
            preset = LoomView.LoomScrollPosition(key: .int(key), offset: line - fraction * height)
        }
        if preset == nil, documentOffset.y > 0.5, let item = topVisibleItem(), let top = screenTop(stableId: item.stableId), let key = rows.key(of: item) {
            preset = LoomView.LoomScrollPosition(key: .int(key), offset: top)
        }
        noteProgrammaticScroll("merge kept top")
        NewsFeedTrace.section("merge") { applyMergeNow(last, revealing: nil, label: "merge kept top \(changes.count)", preset: preset, applyingFirst: Array(changes.dropLast())) }
    }

    private var isMoving: Bool {
        if abs(currentVelocity) > Self.momentumVelocity || isTouchedRecently { return true }
        guard let view, let scroll = feedScroll, let content = view.scrollContentLayers(of: scroll).first else { return false }
        return content.animation(forKey: LoomView.glideAnimationKey) != nil
    }

    private var isTouchedRecently: Bool {
        guard let view, let scroll = feedScroll, view.isScrollTouched(scroll) else { return false }
        let still = max(lastScrollSample?.time ?? 0, momentumMergesQueued)
        return ProcessInfo.processInfo.systemUptime - still < Self.touchedMergeWait
    }

    private func touchesShownRows(_ transition: NewsFeedUpdate) -> Bool {
        let range = visibleRows()
        guard range.location != NSNotFound else { return false }
        let last = range.location + range.length
        return transition.deleted.contains { $0 < last } || transition.inserted.contains { $0.0 < last }
            || transition.updated.contains { $0.0 < last && $0.0 < allItems.count && abs(allItems[$0.0].height - $0.1.height) > 0.5 }
    }

    private func applyMomentumMerges() {
        let waiting = momentumMerges
        momentumMerges = []
        waiting.forEach { applyMerge($0, revealing: nil, label: "merge after scroll") }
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
        applyStructure(transition)
        recomputeOffsets()
        let records = patched ?? NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) }
        publishKeys(records, onlyIfChanged: true, traced: false)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("\(scrollId) headers \(patched == nil ? "rebuilt" : "patched") deleted \(transition.deleted.count) inserted \(transition.inserted.count) updated \(transition.updated.count) rows \(allItems.count)")
        }
        return true
    }

    private func applyStructure(_ transition: NewsFeedUpdate) {
        var items = allItems
        for index in transition.deleted.sorted(by: >) where index < items.count { items.remove(at: index) }
        for (index, item) in transition.inserted.sorted(by: { $0.0 < $1.0 }) { items.insert(item, at: min(index, items.count)) }
        for (index, item) in transition.updated where index < items.count { items[index] = item }
        allItems = items
        layoutRevision &+= 1
        indices = [:]
        for (index, item) in items.enumerated() {
            item.index = index
            indices[item.stableId] = index
        }
    }

    private func park(_ transition: NewsFeedUpdate) {
        if parkedMerges == 0, parkedLanding == nil, holdsVisibleRows(.keep), offsets.count == allItems.count,
           let item = topVisibleItem(), let top = screenTop(stableId: item.stableId) {
            parkedAnchor = (item.stableId, top)
        }
        switch transition.scroll {
        case .top, .bottom:
            parkedLanding = transition.scroll
            parkedAnchor = nil
        case .keep, .saveVisible: break
        }
        applyStructure(transition)
        recomputeOffsets()
        parkedMerges += 1
        guard !parkedApplyScheduled else { return }
        parkedApplyScheduled = true
        NewsIdlePasses.run("\(scrollId).parked", [{ [weak self] in
            guard let self else { return }
            self.parkedApplyScheduled = false
            guard self.isParked, self.parkedMerges > 0, !self.isTornDown, !self.isUnloaded, !self.isRestoring || self.headersOnly else { return }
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
        let count = parkedMerges
        let landing = parkedLanding ?? .keep
        let anchor: LoomView.LoomScrollPosition? = parkedLanding == nil ? parkedAnchor.flatMap { saved in
            item(stableId: saved.id).flatMap { rows.key(of: $0) }.map { LoomView.LoomScrollPosition(key: .int($0), offset: saved.offset) }
        } : nil
        clearParkedState()
        rows.eagerBudget = 0
        NewsFeedTrace.section("merge") {
            applyMergeNow(NewsFeedUpdate(deleted: [], inserted: [], updated: [], scroll: landing), revealing: nil, label: "wake parked \(count)", preset: anchor)
        }
        rows.eagerBudget = NewsFeedRows.recordBudget
        settleUntil = ProcessInfo.processInfo.systemUptime + Self.settleAfterWake
    }

    private func changesHeights(_ transition: NewsFeedUpdate) -> Bool {
        guard transition.onlyUpdates else { return true }
        return transition.updated.contains { $0.0 >= allItems.count || abs(allItems[$0.0].height - $0.1.height) > 0.5 }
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
            } else if revealed != nil || (holdsVisibleRows(transition.scroll) && changesHeights(transition)) {
                anchor = holdScrollPosition(revealing: revealed)
            }
        }
        if let anchor, NewsFeedTrace.enabled { noteProgrammaticScroll("\(label) anchor \(anchor.key) \(anchor.offset)") }
        NewsFeedTrace.section("structure") {
            changes.forEach(applyStructure)
            updateFillingRows(remeasure: false)
        }
        let items = allItems
        let measureWidth = frame.width
        let remeasured = changes.reduce(0) { total, change in total + (change.inserted + change.updated).reduce(0) { $0 + ($1.1.width != measureWidth ? 1 : 0) } }
        let rowsStarted = ProcessInfo.processInfo.systemUptime
        rows.buildRange = NewsFeedTrace.section("range") { mergeBuildRange(items: items, scroll: transition.scroll, anchor: anchor) }
        rows.viewportRange = rows.buildRange.map { let top = ($0.lowerBound + $0.upperBound) / 2 - frame.height / 2; return top ..< top + frame.height }
        rows.keepRange = rows.buildRange.flatMap { keepRange(top: ($0.lowerBound + $0.upperBound) / 2 - frame.height / 2) }
        rows.headKeep = frame.height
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
        if !momentumMerges.isEmpty { applyMomentumMerges() }
        guard !isParked, !isRestoring, !isUnloaded, let view, let scroll = feedScroll, frame.height > 0, offsets.count == allItems.count,
              transition.onlyUpdates else {
            merge(transition)
            return
        }
        jumpProbe?.begin("mode switch")
        defer { jumpProbe?.end() }
        let started = ProcessInfo.processInfo.systemUptime
        let height = frame.height
        let offsetBefore = documentOffset.y
        let oldTops = offsets
        let oldHeights = allItems.map(\.height)
        rows.beginModeSwitch()
        NewsFeedTrace.section("structure") {
            applyStructure(transition)
            updateFillingRows(remeasure: false)
        }
        var position: LoomView.LoomScrollPosition?
        var top = offsetBefore + insets.top
        var pivot = oldTops.indices.first { oldTops[$0] + oldHeights[$0] > offsetBefore } ?? 0
        if let anchor, let index = indices[anchor.stableId], index < offsets.count, let key = rows.key(of: allItems[index]) {
            let screenTop = anchor.top(height: allItems[index].height)
            position = LoomView.LoomScrollPosition(key: .int(key), offset: screenTop)
            top = min(max(0, offsets[index] - screenTop + insets.top), max(0, insets.top + totalHeight + insets.bottom - height))
            pivot = index
        }
        let offsetAfter = top - insets.top
        var lower = CGFloat.greatestFiniteMagnitude
        var upper = -CGFloat.greatestFiniteMagnitude
        if pivot < oldTops.count, pivot < offsets.count {
            let oldPivot = oldTops[pivot] - offsetBefore
            let newPivot = offsets[pivot] - offsetAfter
            let above = oldPivot - newPivot
            let below = oldPivot + oldHeights[pivot] - newPivot - allItems[pivot].height
            for index in allItems.indices where index < oldTops.count && index < offsets.count {
                let newTop = offsets[index] - offsetAfter
                let newHeight = allItems[index].height
                let startTop = index == pivot ? oldPivot : newTop + (index < pivot ? above : below)
                let startHeight = index == pivot ? oldHeights[index] : newHeight
                guard min(startTop, newTop) < height, max(startTop + startHeight, newTop + newHeight) > 0 else { continue }
                lower = min(lower, offsets[index])
                upper = max(upper, offsets[index] + newHeight)
            }
        }
        if lower > upper { (lower, upper) = (top, top + height) }
        let range = lower ..< upper
        rows.buildRange = range
        rows.viewportRange = range
        rows.keepRange = keepRange(top: top)
        rows.headKeep = height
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
        settleUntil = max(settleUntil, ProcessInfo.processInfo.systemUptime + NewsMorphMotion.modeDuration)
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
        if offsets.count != allItems.count { recomputeOffsets() } else { correctHeightDrift() }
    }

    private func recomputeOffsets() {
        _ = rows.takeHeightChange()
        var y: CGFloat = 0
        var changed = offsets.count != allItems.count
        if !changed {
            for index in allItems.indices {
                if offsets[index] != y { changed = true; offsets[index] = y }
                y += allItems[index].height
            }
            if totalHeight != y { changed = true }
        } else {
            offsets.removeAll(keepingCapacity: true)
            offsets.reserveCapacity(allItems.count)
            for item in allItems {
                offsets.append(y)
                y += item.height
            }
        }
        totalHeight = y
        if changed {
            layoutRevision &+= 1
            newsJumpNote("\(scrollId) offsets changed total \(Int(y))")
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
        guard !allItems.isEmpty, offsets.count == allItems.count else { return }
        let wanted = allItems.enumerated().compactMap { index, item -> Int? in
            guard item is NewsPostRowItem, offsets[index] < documentRange.upperBound, offsets[index] + item.height > documentRange.lowerBound else { return nil }
            return rows.key(of: item)
        }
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
        guard !headersOnly, !stubbed.isEmpty, height > 0, !allItems.isEmpty, offsets.count == allItems.count else { return }
        let top = documentOffset.y + insets.top
        var visible: [Int] = []
        for item in allItems[rowRange(from: top - insets.top, to: top + height + insets.top)] {
            if let key = rows.key(of: item), stubbed.contains(key) { visible.append(key) }
        }
        guard !visible.isEmpty else { return }
        realize(keys: visible, reason: "visible", coalesced: true)
    }

    func holdWork(until time: CFTimeInterval) {
        settleUntil = max(settleUntil, time)
        holdTimer.extend(until: settleUntil)
    }

    private var isHoldingWork: Bool { holdTimer.isArmed && ProcessInfo.processInfo.systemUptime < settleUntil }

    private func absorbProgrammaticShift() {
        shiftScrollSample()
        lastOffset = documentOffset.y
    }

    private func shiftScrollSample() {
        if let sample = lastScrollSample { lastScrollSample = (sample.time, sample.offset + documentOffset.y - lastOffset) }
    }

    private func scrolledNow(sampling: Bool = true) {
        if shiftingProgrammatically {
            absorbProgrammaticShift()
            return
        }
        if sampling {
            if absorbsScrollShift { shiftScrollSample() } else { sampleVelocity() }
        }
        if isHoldingWork {
            syncOffsetsIfNeeded()
            lastOffset = documentOffset.y
            return
        }
        evictionTimer.push(delay: Self.evictIdle)
        rows.leadsDown = currentVelocity >= 0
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
                reason = "after a mode switch, model content \(Int(insets.top + totalHeight + insets.bottom)) laid out \(Int(scroll.contentSize.height))"
            }
            NewsFeedTrace.log("\(scrollId)\(headersOnly ? " header list" : "") offset moved \(Int(lastOffset)) -> \(Int(offset)) without a switch or jump, last programmatic scroll: \(reason)")
            if reason == "unknown", !loggedUnknownMove {
                loggedUnknownMove = true
                NewsFeedTrace.log("\(scrollId) unknown move stack: \(Thread.callStackSymbols.dropFirst().prefix(16).joined(separator: " < "))")
            }
        }
        let down = offset > lastOffset
        let up = offset < lastOffset
        lastOffset = offset
        guard range.location != NSNotFound, let edgeHandler else { return }
        let required = allItems.count / 6
        let edge: Edge? = (down && allItems.count - (range.location + range.length) <= required) ? .bottom : (up && range.location <= required ? .top : nil)
        guard let edge else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastEdgeTime >= 0.05 else { return }
        lastEdgeTime = now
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

struct NewsFeedModeAnchor {
    let stableId: AnyHashable
    let screenTop: CGFloat?
    let line: CGFloat
    let fraction: CGFloat

    func top(height: CGFloat) -> CGFloat { screenTop ?? line - fraction * height }

    func moved(by dy: CGFloat) -> NewsFeedModeAnchor {
        NewsFeedModeAnchor(stableId: stableId, screenTop: screenTop.map { $0 + dy }, line: line + dy, fraction: fraction)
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
