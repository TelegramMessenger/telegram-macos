import Cocoa
import InputDataUI
import LoomCore
import LoomUI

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
        if let maximumWidth {
            bounds.size.width = min(bounds.width, maximumWidth)
        }
        return bounds
    }
}

final class NewsFeedList {
    enum Edge {
        case top
        case bottom
    }

    let rows: NewsFeedRows
    let scrollId: String
    let surface: NewsLoomSurface
    var insetsChanged: (() -> Void)?
    private(set) var allItems: [NewsRow] = []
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
    private var switchRanges: (build: Range<CGFloat>, viewport: Range<CGFloat>)?
    private var placementWatchUntil: CFTimeInterval = 0
    private var placementWatchScheduled = false
    private static let placementWatchDuration: CFTimeInterval = 0.6
    private static let placementWatchInterval: Double = 1.0 / 60.0

    private let prefetcher: NewsPayloadPrefetcher
    let jumpProbe: NewsScrollJumpProbe?

    init(scope: Int, scrollId: String, surface: NewsLoomSurface) {
        self.rows = NewsFeedRows(scope: scope, scrollId: scrollId)
        self.scrollId = scrollId
        self.surface = surface
        self.prefetcher = NewsPayloadPrefetcher(label: scrollId)
        self.jumpProbe = NewsScrollJumpProbe.make(name: scrollId)
        prefetcher.delivered = { [weak self] job, payload, elapsed in
            self?.attachPrefetched(job, payload, elapsed: elapsed)
        }
        rows.scrolled = { [weak self] in
            self?.didScroll()
        }
        rows.republish = { [weak self] in
            self?.republishRows()
        }
        rows.galleryMoved = { [weak self] in
            self?.refreshStickyAvatars()
        }
        jumpProbe?.attach(self)
    }

    func quietRows(adding added: Set<AnyHashable>, removing removed: Set<AnyHashable>) {
        setQuietRows(rows.quietRows.subtracting(removed).union(added))
    }

    func clearQuietRows() {
        setQuietRows([])
    }

    private func setQuietRows(_ next: Set<AnyHashable>) {
        guard next != rows.quietRows else { return }
        rows.quietRows = next
        republishRows()
    }

    private(set) var isDormant = false
    var headersOnly = false {
        didSet {
            guard headersOnly != oldValue else { return }
            if !isTornDown {
                rows.dropsAll = headersOnly
            }
            if headersOnly {
                prefetcher.cancel()
            }
            NewsFeedTrace.log("\(scrollId) headers only \(headersOnly)")
            republishRows()
        }
    }
    private var republishPending = false
    private var republishScheduled = false
    private var lastRepublishEnd: CFTimeInterval = 0
    private(set) var lastRepublishCost: CFTimeInterval = 0
    private var lastFillCost: CFTimeInterval = 0
    private var settleUntil: CFTimeInterval = 0
    private static let settleAfterWake: CFTimeInterval = 0.05
    private(set) var fillStats: (passes: Int, fill: Double, layout: Double, maxFill: Double, maxLayout: Double) = (0, 0, 0, 0, 0)
    private var parkedMerges = 0
    private var parkedLanding: NewsFeedScroll?
    private var parkedAnchor: (id: AnyHashable, offset: CGFloat)?
    private static let frameInterval: CFTimeInterval = 1.0 / 60.0
    private static let idleShare: CFTimeInterval = 1.5
    private(set) var republishCount = 0

    private var isParked: Bool {
        isDormant && view?.window == nil
    }

    private static let keepScreens: CGFloat = 2
    private static let evictScreens: CGFloat = 4
    private static let dormantScreens: CGFloat = 1
    private static let evictIdle: Double = 0.25
    private var lastEvictionTop: CGFloat?
    private var evictionCheck: DispatchWorkItem?
    private var evictionDue: CFTimeInterval = 0

    private func scheduleIdleEviction() {
        evictionDue = CACurrentMediaTime() + NewsFeedList.evictIdle
        guard evictionCheck == nil else { return }
        armEvictionCheck(after: NewsFeedList.evictIdle)
    }

    private func armEvictionCheck(after delay: Double) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.evictionCheck = nil
            let remaining = self.evictionDue - CACurrentMediaTime()
            if remaining > 0.001 {
                self.armEvictionCheck(after: remaining)
                return
            }
            guard !self.isParked, let last = self.lastEvictionTop, abs(self.documentOffset.y + self.insets.top - last) > self.frame.height else { return }
            self.republishRows()
        }
        evictionCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func nearViewport(_ key: Int) -> Bool {
        guard let item = rows.row(forKey: key), let index = indices[item.stableId], index < offsets.count else { return false }
        let height = frame.height
        let top = documentOffset.y + insets.top
        let rowTop = offsets[index]
        return rowTop < top + height * 2 && rowTop + item.height > top - height
    }

    private func keepRange(top: CGFloat) -> Range<CGFloat>? {
        let height = frame.height
        guard height > 0 else { return nil }
        let screens = isDormant ? NewsFeedList.dormantScreens : NewsFeedList.evictScreens
        let velocity = isDormant ? 0 : currentVelocity
        let lead = abs(velocity) * NewsFeedList.prefetchLead
        let down = velocity >= 0
        return (top - height * screens - (down ? 0 : lead)) ..< (top + height * (1 + screens) + (down ? lead : 0))
    }

    private func trimDormant() {
        guard frame.height > 0, !allItems.isEmpty else { return }
        NewsFeedTrace.section("trim") {
            rows.keepRange = keepRange(top: documentOffset.y + insets.top)
            rows.headKeep = frame.height
            let updated = Value.list(rows.update(allItems, width: frame.width))
            relieveAllocatorAfterRelease()
            if updated != keys {
                keys = updated
                publish?(keys)
            }
        }
        NewsFeedTrace.log("\(scrollId) trimmed rows \(allItems.count) evicted \(rows.evictedCount)")
    }

    func setDormant(_ dormant: Bool) {
        guard dormant != isDormant else { return }
        isDormant = dormant
        NewsFeedTrace.log("\(scrollId) dormant \(dormant) pending \(republishPending) parked \(parkedMerges) placeholders \(rows.stubbedKeys.count)")
        if dormant {
            prefetcher.cancel()
            scheduleTeardown()
        } else {
            teardownWork?.cancel()
            teardownWork = nil
        }
        if dormant, parkedMerges == 0, !republishPending {
            trimDormant()
        }
        guard !dormant else { return }
        if isTornDown {
            isTornDown = false
            teardownGeneration += 1
            rows.dropsAll = headersOnly
            republishPending = true
            NewsFeedTrace.log("\(scrollId) restore after teardown rows \(allItems.count)")
        }
        if parkedMerges > 0 {
            applyParked()
        } else if republishPending {
            flushRepublish()
        } else {
            scheduleFill()
        }
        updatePrefetch()
        DispatchQueue.main.async { [weak self] in
            self?.updatePrefetch()
        }
    }

    private static let preparedKeep: CFTimeInterval = 10

    private static var teardownDelay: Double {
        NewsUnload.enabled ? NewsUnload.delay + NewsUnload.teardownMargin : 180
    }
    private var teardownWork: DispatchWorkItem?
    private(set) var isTornDown = false
    private var teardownGeneration = 0
    private static let teardownSlice = 20

    private func scheduleTeardown() {
        teardownWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.tearDown()
        }
        teardownWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NewsFeedList.teardownDelay, execute: work)
    }

    private func tearDown() {
        teardownWork = nil
        guard isDormant, !isTornDown, !allItems.isEmpty else { return }
        isTornDown = true
        prefetcher.cancel()
        teardownGeneration += 1
        let generation = teardownGeneration
        let ids = allItems.map(\.stableId)
        var steps: [() -> Void] = stride(from: 0, to: ids.count, by: NewsFeedList.teardownSlice).map { start in
            let slice = Array(ids[start ..< min(start + NewsFeedList.teardownSlice, ids.count)])
            return { [weak self] in
                self?.tearDownSlice(slice, generation: generation)
            }
        }
        steps.append { [weak self] in
            self?.finishTeardown(generation)
        }
        NewsIdlePasses.run("\(scrollId).teardown", steps)
    }

    private func tearDownSlice(_ ids: [AnyHashable], generation: Int) {
        guard generation == teardownGeneration, isDormant, isTornDown else { return }
        NewsFeedTrace.section("teardown") {
            guard let dropped = rows.drop(ids) else { return }
            keys = .list(dropped)
            publish?(keys)
        }
    }

    private func finishTeardown(_ generation: Int) {
        guard generation == teardownGeneration, isDormant, isTornDown else { return }
        rows.dropsAll = true
        NewsFeedTrace.section("teardown") {
            _ = placeStickyAvatars(rebuildsOverlay: true)
        }
        onTeardown?()
        NewsFeedTrace.log("\(scrollId) teardown rows \(allItems.count) released \(rows.releasedCount)")
        scheduleAllocatorRelief(after: NewsFeedList.reliefDelay)
    }

    var onTeardown: (() -> Void)?
    private(set) var isUnloaded = false
    private(set) var isRestoring = false
    private var restoreAnchor: LoomView.LoomScrollPosition?
    var restoreReading: NewsFeedModeAnchor?
    private(set) var lastSwitchAnchor: NewsFeedModeAnchor?
    private var scrollReason: (reason: String, at: CFTimeInterval)?
    private var userScrollUntil: CFTimeInterval = 0
    private var userScrollStarted: CFTimeInterval = 0
    private var loggedUnknownMove = false
    private static let userMomentumWindow: CFTimeInterval = 1.5

    func noteProgrammaticScroll(_ reason: String) {
        scrollReason = (reason, CACurrentMediaTime())
    }

    var isUserScrolling: Bool {
        CACurrentMediaTime() < userScrollUntil
    }

    func recentProgrammaticScroll(within window: CFTimeInterval) -> String? {
        scrollReason.flatMap { CACurrentMediaTime() - $0.at < window ? $0.reason : nil }
    }

    func modelScreenTop(key: Value) -> CGFloat? {
        guard let int = key.asInt, let row = rows.row(forKey: int), let index = indices[row.stableId], index < offsets.count else { return nil }
        return offsets[index] - documentOffset.y
    }
    private var restoreOffset: CGFloat?
    private var restoreHeld = false

    var publishedRecords: [Value] {
        keys.asList ?? []
    }

    func takeSnapshot(headers: Bool) -> NewsFeedListSnapshot? {
        guard !isUnloaded, let view, let scroll = feedScroll, let taken = rows.snapshot(band: NewsUnload.band, headers: headers) else { return nil }
        let anchor = view.scrollPosition(of: scroll)
        let top = anchor.flatMap { $0.key.asInt }.flatMap { rows.row(forKey: $0) }?.feedPost?.identity
        return NewsFeedListSnapshot(records: taken.records, avatars: sticky.overlayValue, retained: taken.retained, keyMap: taken.keyMap, nextKey: taken.nextKey, anchor: anchor, scrollOffset: scroll.scrollOffset.y, topIdentity: top)
    }

    func unload(retaining retained: [Int: NewsRow]) {
        teardownWork?.cancel()
        teardownWork = nil
        evictionCheck?.cancel()
        evictionCheck = nil
        prefetcher.cancel()
        momentumMerges.removeAll()
        parkedMerges = 0
        parkedLanding = nil
        parkedAnchor = nil
        republishPending = false
        if let liveObserver {
            liveObserver.view.removeLiveScrollObserver(liveObserver.id)
        }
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
        restoreHeld = false
        rows.dropsAll = headersOnly
        sticky.reset()
        rows.unload(retaining: retained)
        isUnloaded = true
        NewsFeedTrace.log("\(scrollId) unload restore unloaded retained \(retained.count)")
        isRestoring = false
        restoreAnchor = nil
        restoreOffset = nil
        scheduleAllocatorRelief(after: NewsFeedList.reliefDelay)
    }

    func restore(_ snapshot: NewsFeedListSnapshot?) {
        isUnloaded = false
        guard let snapshot else { return }
        rows.restore(snapshot)
        keys = .list(snapshot.records)
        sticky.reset(overlay: snapshot.avatars)
        restoreAnchor = snapshot.anchor
        restoreOffset = snapshot.scrollOffset
        isRestoring = true
        publish?(keys)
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

    private static let prefetchLead: CGFloat = 0.35
    private static let reliefDelay: Double = 1
    private var reliefCheck: DispatchWorkItem?

    private func relieveAllocatorAfterRelease() {
        guard rows.releasedCount > 0 else { return }
        scheduleAllocatorRelief(after: NewsFeedList.reliefDelay)
    }

    private func scheduleAllocatorRelief(after delay: Double) {
        reliefCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reliefCheck = nil
            if let last = self.lastScrollSample, CACurrentMediaTime() - last.time < NewsFeedList.reliefDelay {
                self.scheduleAllocatorRelief(after: NewsFeedList.reliefDelay)
                return
            }
            LoomCaches.relieveAllocatorSoon(after: 0)
        }
        reliefCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func firstRow(endingAfter y: CGFloat) -> Int {
        var low = 0
        var high = min(offsets.count, allItems.count)
        while low < high {
            let mid = (low + high) / 2
            if offsets[mid] + allItems[mid].height <= y {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private func updatePrefetch() {
        let height = frame.height
        guard !isDormant, !headersOnly, view?.window != nil, height > 0, !allItems.isEmpty, offsets.count == allItems.count else {
            prefetcher.cancel()
            return
        }
        let velocity = currentVelocity
        let lead = abs(velocity) * NewsFeedList.prefetchLead
        let down = velocity >= 0
        let top = documentOffset.y + insets.top
        let bottom = top + height
        let bandTop = top - height * NewsFeedList.keepScreens - (down ? 0 : lead)
        let bandBottom = bottom + height * NewsFeedList.keepScreens + (down ? lead : 0)
        var candidates: [(row: NewsRow, score: CGFloat)] = []
        var index = firstRow(endingAfter: bandTop)
        while index < allItems.count, offsets[index] < bandBottom {
            let item = allItems[index]
            if let post = item as? NewsPostRowItem, !post.hasPayload {
                let rowTop = offsets[index]
                let rowBottom = rowTop + item.height
                let score: CGFloat
                if rowBottom <= top {
                    score = down ? (top - rowBottom) * 4 : top - rowBottom
                } else if rowTop >= bottom {
                    score = down ? rowTop - bottom : (rowTop - bottom) * 4
                } else {
                    score = -1
                }
                candidates.append((item, score))
            }
            index += 1
        }
        candidates.sort { $0.score < $1.score }
        prefetcher.request(candidates.isEmpty ? [] : rows.payloadJobs(candidates.map(\.row)))
    }

    func prefetchPayloads(documentRange: Range<CGFloat>) {
        guard !isDormant, !headersOnly, !allItems.isEmpty, offsets.count == allItems.count else { return }
        var candidates: [NewsRow] = []
        var index = firstRow(endingAfter: documentRange.lowerBound)
        while index < allItems.count, offsets[index] < documentRange.upperBound {
            if let post = allItems[index] as? NewsPostRowItem, !post.hasPayload {
                candidates.append(post)
            }
            index += 1
        }
        rows.preparedRange = (documentRange, CACurrentMediaTime() + NewsFeedList.preparedKeep)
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
        scheduleRepublish()
    }

    private func scheduleRepublish() {
        guard !republishScheduled else { return }
        republishScheduled = true
        let now = CACurrentMediaTime()
        let wait = max(lastRepublishEnd + max(NewsFeedList.frameInterval, lastRepublishCost * NewsFeedList.idleShare), settleUntil) - now
        let flush: () -> Void = { [weak self] in
            guard let self else { return }
            self.republishScheduled = false
            self.flushRepublish()
        }
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: flush)
        } else {
            DispatchQueue.main.async(execute: flush)
        }
    }

    private func flushRepublish() {
        guard republishPending, !isParked else { return }
        republishPending = false
        republishCount += 1
        let started = CACurrentMediaTime()
        NewsFeedTrace.section("republish") { republishRowsNow() }
        lastRepublishEnd = CACurrentMediaTime()
        lastRepublishCost = lastRepublishEnd - started
    }

    private func republishRowsNow() {
        jumpProbe?.begin("republish")
        defer { jumpProbe?.end() }
        recomputeOffsets()
        let rowsChanged = applyRows()
        let stickyChanged = NewsFeedTrace.section("sticky") { syncStickyAvatars() }
        if rowsChanged || stickyChanged {
            NewsViewUpdates.shared.request(view)
        }
        scheduleFill()
    }

    private var scrollVelocity: CGFloat = 0
    private var lastScrollSample: (time: CFTimeInterval, offset: CGFloat)?
    private var fillScheduled = false
    private var reportedPlaceholders = Set<Int>()
    private static let fillInterval: Double = 1.0 / 60.0
    private static let velocityRest: CFTimeInterval = 0.12

    private func sampleVelocity() {
        let now = CACurrentMediaTime()
        let offset = documentOffset.y
        if let last = lastScrollSample, now > last.time {
            let instant = (offset - last.offset) / CGFloat(now - last.time)
            scrollVelocity = now - last.time > NewsFeedList.velocityRest ? instant : scrollVelocity * 0.5 + instant * 0.5
        }
        lastScrollSample = (now, offset)
    }

    private var currentVelocity: CGFloat {
        guard let last = lastScrollSample, CACurrentMediaTime() - last.time < NewsFeedList.velocityRest else { return 0 }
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
            guard let item = rows.row(forKey: key), let index = indices[item.stableId], index < offsets.count else { continue }
            let rowTop = offsets[index]
            let rowBottom = rowTop + item.height
            guard rowBottom > top - height, rowTop < bottom + height else { continue }
            let ahead = down ? rowTop - bottom : top - rowBottom
            scored.append((key, max(-1, ahead)))
        }
        for key in stubbed {
            guard let item = rows.row(forKey: key), let index = indices[item.stableId], index < offsets.count else { continue }
            let rowTop = offsets[index]
            let rowBottom = rowTop + item.height
            guard rowBottom > top - height * NewsFeedList.keepScreens, rowTop < bottom + height * NewsFeedList.keepScreens else { continue }
            if let post = item as? NewsPostRowItem, !post.hasPayload { continue }
            let score: CGFloat
            if rowBottom <= top {
                score = down ? (top - rowBottom) * 4 : top - rowBottom
            } else if rowTop >= bottom {
                score = down ? rowTop - bottom : (rowTop - bottom) * 4
            } else {
                score = -1
            }
            scored.append((key, score))
        }
        scored.sort { $0.score < $1.score }
        return scored.map(\.key)
    }

    private func scheduleFill() {
        guard !fillScheduled, !isParked, !headersOnly, !rows.stubbedKeys.isEmpty || !rows.lazyKeys.isEmpty else { return }
        fillScheduled = true
        let delay = max(NewsFeedList.fillInterval, lastFillCost * NewsFeedList.idleShare, settleUntil - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.fillScheduled = false
            guard !self.isParked else { return }
            self.runFill()
        }
    }

    private func runFill() {
        let priority = fillPriority()
        guard !priority.isEmpty else { return }
        let started = CACurrentMediaTime()
        let urgent = nearViewport(priority[0])
        jumpProbe?.begin("fill \(priority.count)")
        defer { jumpProbe?.end() }
        let filled: [Value]? = NewsFeedTrace.section("fill") { rows.fill(priority: priority, budget: NewsFeedRows.recordBudget) }
        let filledAt = CACurrentMediaTime()
        correctHeightDrift()
        if let filled {
            keys = .list(filled)
            NewsFeedTrace.section("publish") { publish?(keys) }
            if urgent {
                NewsViewUpdates.shared.request(view)
            }
        }
        let ended = CACurrentMediaTime()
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
            guard let item = rows.row(forKey: key), let index = indices[item.stableId], index < offsets.count else { continue }
            let rowTop = offsets[index]
            if rowTop < bottom, rowTop + item.height > top {
                reportedPlaceholders.insert(key)
                NewsFeedTrace.log(String(format: "placeholder visible key %d velocity %.0f px/s", key, currentVelocity))
            }
        }
    }

    private var layoutDocumentY: CGFloat {
        heldDocumentOffset ?? documentOffset.y
    }

    private func currentBuildRange() -> Range<CGFloat>? {
        let height = frame.height
        guard height > 0 else { return nil }
        let top = layoutDocumentY + insets.top
        return (top - height / 2) ..< (top + height * 1.5)
    }

    private func currentViewportRange() -> Range<CGFloat>? {
        let height = frame.height
        guard height > 0 else { return nil }
        let top = layoutDocumentY + insets.top
        return top ..< top + height
    }

    private func mergeBuildRange(items: [NewsRow], scroll: NewsFeedScroll, anchor: LoomView.LoomScrollPosition?) -> Range<CGFloat>? {
        let height = frame.height
        guard height > 0 else { return nil }
        var top = documentOffset.y + insets.top
        if let anchor, let key = anchor.key.asInt, let row = rows.row(forKey: key), let index = items.firstIndex(where: { $0.stableId == row.stableId }) {
            top = items.prefix(index).reduce(0) { $0 + $1.height } - anchor.offset + insets.top
        } else {
            switch scroll {
            case .top:
                top = 0
            case let .bottom(id):
                if let index = items.firstIndex(where: { $0.stableId == id }) {
                    top = items.prefix(index + 1).reduce(0) { $0 + $1.height } - height + insets.top
                }
            case .keep, .saveVisible:
                break
            }
        }
        return (top - height / 2) ..< (top + height * 1.5)
    }

    private func applyRows() -> Bool {
        if isParked {
            republishPending = true
            return false
        }
        if isRestoring || isUnloaded {
            return false
        }
        rows.buildRange = switchRanges?.build ?? currentBuildRange()
        rows.viewportRange = switchRanges?.viewport ?? currentViewportRange()
        rows.keepRange = keepRange(top: layoutDocumentY + insets.top)
        rows.headKeep = frame.height
        lastEvictionTop = layoutDocumentY + insets.top
        let updated = Value.list(NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) })
        newsJumpNote("\(scrollId) records keep \(rows.keepRange.map { "\(Int($0.lowerBound))..<\(Int($0.upperBound))" } ?? "-") evicted \(rows.evictedCount) stubbed \(rows.stubbedKeys.count)")
        relieveAllocatorAfterRelease()
        publishedWidth = frame.width
        recomputeOffsets()
        updatePrefetch()
        guard updated != keys else { return false }
        keys = updated
        NewsFeedTrace.section("publish") { publish?(keys) }
        return true
    }

    @discardableResult
    private func syncStickyAvatars() -> Bool {
        syncOffsetsIfNeeded()
        let change = placeStickyAvatars(rebuildsOverlay: true)
        var changed = change.overlay
        if !change.changedRowIds.isEmpty, let refreshed = NewsFeedTrace.section("avatars", { rows.refreshAvatars(change.changedRowIds) }) {
            keys = .list(refreshed)
            NewsFeedTrace.section("publish") { publish?(keys) }
            changed = true
        }
        return changed
    }

    func holdAvatarsWithRows(until time: CFTimeInterval) {
        jumpProbe?.begin("avatars hold")
        defer { jumpProbe?.end() }
        avatarsRigid = true
        avatarsRigidGeneration += 1
        let generation = avatarsRigidGeneration
        let affected = sticky.suspend()
        if let refreshed = NewsFeedTrace.section("avatars", { rows.refreshAvatars(affected) }) {
            keys = .list(refreshed)
            NewsFeedTrace.section("publish") { publish?(keys) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - CACurrentMediaTime())) { [weak self] in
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
        if !change.changedRowIds.isEmpty, let refreshed = NewsFeedTrace.section("avatars", { rows.refreshAvatars(change.changedRowIds) }) {
            keys = .list(refreshed)
            NewsFeedTrace.section("publish") { publish?(keys) }
        }
        if change.any {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view?.updateNow()
            CATransaction.commit()
        }
    }

    private func placeStickyAvatars(rebuildsOverlay: Bool = false) -> NewsStickyAvatarCoordinator.Change {
        if isRestoring || isUnloaded || avatarsRigid || headersOnly {
            return NewsStickyAvatarCoordinator.Change(rows: false, overlay: false)
        }
        let viewportTop = (heldDocumentOffset ?? documentOffset.y) + insets.top
        placedViewportTop = viewportTop
        return sticky.update(items: allItems, revision: layoutRevision, itemById: { [weak self] id in self?.item(stableId: id) }, viewportTop: viewportTop, viewportInset: insets.top, viewportHeight: frame.height, rebuildsOverlay: rebuildsOverlay)
    }

    private func watchPlacement() {
        placementWatchUntil = CACurrentMediaTime() + NewsFeedList.placementWatchDuration
        guard !placementWatchScheduled else { return }
        schedulePlacementWatch()
    }

    private func schedulePlacementWatch() {
        placementWatchScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + NewsFeedList.placementWatchInterval) { [weak self] in
            guard let self else { return }
            self.placementWatchScheduled = false
            self.resyncWithDrawnOffset()
            if CACurrentMediaTime() < self.placementWatchUntil {
                self.schedulePlacementWatch()
            }
        }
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
        if !change.changedRowIds.isEmpty, let refreshed = NewsFeedTrace.section("avatars", { rows.refreshAvatars(change.changedRowIds) }) {
            keys = .list(refreshed)
            NewsFeedTrace.section("publish") { publish?(keys) }
        }
        NewsViewUpdates.shared.request(view)
    }

    func playLens(stableIds: [AnyHashable], delay: Double, stagger: Double, landing: Bool = false) {
        let indices = Set(stableIds.compactMap { item(stableId: $0)?.index }).sorted()
        let visibleHeight = frame.height
        var runs: [[Int]] = []
        for index in indices where landing || rectOf(index: index).minY < visibleHeight {
            if let last = runs.last?.last, last + 1 == index {
                runs[runs.count - 1].append(index)
            } else {
                runs.append([index])
            }
        }
        rows.markFresh(runs.map { $0.compactMap { item(at: $0) } }, now: CACurrentMediaTime(), delay: delay, stagger: stagger, landing: landing)
        republishRows()
    }

    func playCascade(stagger: Double, maxIndex: Int) {
        let topInset = insets.top
        let viewport = NSMakeRect(0, documentOffset.y + topInset, frame.width, frame.height - topInset)
        var cascading: [NewsRow] = []
        enumerateVisibleItems(inset: topInset, with: { item in
            if rectOf(item: item).intersects(viewport) { cascading.append(item) }
            return true
        })
        rows.markCascade(cascading, now: CACurrentMediaTime(), stagger: stagger, maxIndex: maxIndex)
        republishRows()
    }

    func closeRevealedRows() {
        rows.closeReveal()
    }

    deinit {
        if let liveObserver {
            liveObserver.view.removeLiveScrollObserver(liveObserver.id)
        }
    }

    var view: LoomView? {
        return surface.view
    }

    var feedScroll: Element? {
        return view?.scrollElement(id: scrollId)
    }

    var frame: NSRect {
        var frame = surface.bounds
        if surface.maximumWidth != nil, let scroll = feedScroll, scroll.frame.height > 0 {
            frame.size.height = scroll.frame.height
            frame.size.width = max(0, scroll.frame.width - surface.contentInset * 2)
        }
        return frame
    }

    func viewAttached() {
        rows.view = view
        observeLiveScroll()
    }

    var contentInsets: NSEdgeInsets {
        get { insets }
        set {
            guard newValue.top != insets.top || newValue.bottom != insets.bottom else { return }
            jumpProbe?.begin("insets \(Int(newValue.top)) \(Int(newValue.bottom))")
            defer { jumpProbe?.end() }
            insets = newValue
            insetsChanged?()
            if !updateFillingRows(), syncStickyAvatars() {
                view?.updateNow()
            }
        }
    }

    var documentOffset: NSPoint {
        if let scroll = feedScroll {
            return NSPoint(x: 0, y: scroll.scrollOffset.y - insets.top)
        }
        return NSPoint(x: 0, y: -insets.top)
    }

    var liveDocumentOffset: NSPoint {
        return documentOffset
    }

    var documentSize: NSSize {
        return NSSize(width: frame.width, height: totalHeight)
    }

    var count: Int {
        return allItems.count
    }

    func subscribe(view: LoomView?, update: @escaping (Value) -> Void) -> () -> Void {
        if let view {
            surface.view = view
            viewAttached()
        }
        publish = update
        update(keys)
        return { [weak self] in
            self?.publish = nil
        }
    }

    func subscribeAvatars(update: @escaping (Value) -> Void) -> () -> Void {
        return sticky.subscribe(update: update)
    }

    func item(at index: Int) -> NewsRow? {
        guard index >= 0, index < allItems.count else { return nil }
        return allItems[index]
    }

    func item(stableId: AnyHashable) -> NewsRow? {
        return indices[stableId].map { allItems[$0] }
    }

    func rectOf(index: Int) -> NSRect {
        guard index >= 0, index < allItems.count else { return .zero }
        return NSMakeRect(0, offsets[index], frame.width, allItems[index].height)
    }

    func rectOf(item: NewsRow) -> NSRect {
        guard let index = indices[item.stableId], allItems[index] === item else { return .zero }
        return rectOf(index: index)
    }

    func visibleRows(_ inset: CGFloat = 0) -> NSRange {
        guard !allItems.isEmpty, offsets.count == allItems.count else { return NSMakeRange(NSNotFound, 0) }
        let top = documentOffset.y - inset
        let bottom = documentOffset.y + frame.height + inset
        var first: Int?
        var last = -1
        var index = firstRow(endingAfter: top)
        while index < allItems.count {
            let minY = offsets[index]
            if minY >= bottom { break }
            if first == nil { first = index }
            last = index
            index += 1
        }
        guard let first else { return NSMakeRange(NSNotFound, 0) }
        return NSMakeRange(first, last - first + 1)
    }

    func isVisible(_ item: NewsRow) -> Bool {
        guard let index = indices[item.stableId], allItems[index] === item else { return false }
        return NSLocationInRange(index, visibleRows())
    }

    func enumerateVisibleItems(inset: CGFloat = 0, with f: (NewsRow) -> Bool) {
        let range = visibleRows(inset)
        guard range.location != NSNotFound else { return }
        for index in range.location ..< range.location + range.length where !f(allItems[index]) {
            return
        }
    }

    func visible() -> NewsFeedRows.Visible? {
        guard view != nil else { return nil }
        let inset = insets.top
        let viewport = CGRect(x: 0, y: documentOffset.y + inset, width: frame.width, height: max(0, frame.height - inset))
        var rows: [(item: NewsRow, frame: CGRect)] = []
        enumerateVisibleItems { item in
            if let post = item as? NewsPostRowItem {
                self.rows.syncGalleryOffset(post)
            }
            rows.append((item, rectOf(item: item)))
            return true
        }
        return NewsFeedRows.Visible(viewport: viewport, rows: rows)
    }

    func addScroll(_ listener: @escaping () -> Void) {
        scrollListeners.append(listener)
    }

    func addVisibleRangeListener(_ listener: @escaping () -> Void) {
        rangeListeners.append(listener)
    }

    func setEdgeHandler(_ handler: @escaping (Edge) -> Void) {
        edgeHandler = handler
    }

    func addLiveScroll(started: @escaping () -> Void, ended: @escaping () -> Void) {
        liveStarted.append(started)
        liveEnded.append(ended)
        observeLiveScroll()
    }

    func scrollToTop(animated: Bool) {
        scroll(toDocumentY: -insets.top, animated: animated)
    }

    func scroll(toDocumentY y: CGFloat, animated: Bool) {
        noteProgrammaticScroll("scroll to \(Int(y))")
        guard let view else { return }
        view.updateNow()
        guard let scroll = feedScroll else { return }
        view.scroll(scroll, toOffset: y + insets.top, animated: animated)
    }

    func scroll(to target: NewsFeedScroll) {
        switch target {
        case .top:
            scrollToTop(animated: false)
        case let .bottom(id):
            guard let item = item(stableId: id) else { return }
            let rect = rectOf(item: item)
            let height = max(0, frame.height - insets.bottom)
            scroll(toDocumentY: rect.maxY - height, animated: false)
        case .keep, .saveVisible:
            break
        }
    }

    func noteHeightOfRow(_ index: Int, _ animated: Bool = false) {
        guard item(at: index) != nil else { return }
        recomputeOffsets()
        republishRows()
    }

    private func holdsVisibleRows(_ scroll: NewsFeedScroll) -> Bool {
        switch scroll {
        case .saveVisible:
            return true
        case .keep:
            return documentOffset.y + insets.top > 0.5
        case .top, .bottom:
            return false
        }
    }

    func screenTop(stableId: AnyHashable) -> CGFloat? {
        guard let index = indices[stableId], index < offsets.count else { return nil }
        return offsets[index] - documentOffset.y
    }

    func modeAnchor(stableId: AnyHashable, line: CGFloat, shown: CGFloat = 0, keepsTop: Bool) -> NewsFeedModeAnchor? {
        guard let index = indices[stableId], index < offsets.count, let item = item(at: index) else { return nil }
        let top = offsets[index] - documentOffset.y
        let fraction = min(1, max(0, (line + shown - top) / max(1, item.height)))
        return NewsFeedModeAnchor(stableId: stableId, screenTop: keepsTop ? top : nil, line: line + shown, fraction: fraction)
    }

    private func readingLineAnchor(_ view: LoomView, scroll: Element) -> LoomView.LoomScrollPosition? {
        guard let visible = view.scrollPosition(of: scroll) else { return nil }
        guard let list = view.runtime.lazyForEaches.first(where: { NewsFeedList.isInside($0, scroll) }),
              let first = view.runtime.lazyIndex(of: visible.key, in: list, hint: nil) else { return visible }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        guard first < offsets.count, offsets.count == heights.count else { return visible }
        let line = insets.top + max(0, scroll.frame.height - insets.top) / 3
        var index = first
        while index + 1 < offsets.count, visible.offset + offsets[index] - offsets[first] + heights[index] <= line {
            index += 1
        }
        guard index != first else { return visible }
        let key: Value?
        if let slots = list.lazyRows, index < slots.count, let row = slots[index] {
            key = view.runtime.rowKey(of: row)
        } else if case let .record(record)? = publishedRecords.indices.contains(index) ? publishedRecords[index] : nil {
            key = record["key"]
        } else {
            key = nil
        }
        guard let key else { return visible }
        return LoomView.LoomScrollPosition(key: key, offset: visible.offset + offsets[index] - offsets[first])
    }

    private func holdScrollPosition(revealing revealed: AnyHashable? = nil) -> LoomView.LoomScrollPosition? {
        guard let view, let held = feedScroll else { return nil }
        let anchor: LoomView.LoomScrollPosition?
        if let revealed, let item = item(stableId: revealed), let key = rows.key(of: item) {
            anchor = LoomView.LoomScrollPosition(key: .int(key), offset: insets.top)
        } else {
            anchor = readingLineAnchor(view, scroll: held)
        }
        if let anchor {
            view.setScrollPosition(anchor, in: held, updateImmediately: false)
        }
        return anchor
    }

    private func topVisibleItem() -> NewsRow? {
        let line = documentOffset.y + insets.top
        for (index, item) in allItems.enumerated() where index < offsets.count && offsets[index] + item.height > line + 0.5 {
            return item
        }
        return nil
    }

    private func heldOffset(_ anchor: LoomView.LoomScrollPosition) -> CGFloat? {
        guard let key = anchor.key.asInt, let row = rows.row(forKey: key), let index = indices[row.stableId], index < offsets.count else { return nil }
        let maxOffset = max(0, insets.top + totalHeight + insets.bottom - frame.height) - insets.top
        return min(max(offsets[index] - anchor.offset, -insets.top), maxOffset)
    }

    private func releaseIfPlaced(_ anchor: LoomView.LoomScrollPosition) {
        guard let view, let held = feedScroll else { return }
        let maxOffset = held.contentSize.height - held.frame.height
        let pinnedToEnd = maxOffset > 0 && held.scrollOffset.y >= maxOffset - 0.5
        let key = anchor.key.asInt
        let gone = key.map { rows.row(forKey: $0) == nil } ?? false
        if let placed = view.scrollPosition(of: held), placed.key == anchor.key, abs(placed.offset - anchor.offset) < 0.5 {
            view.setScrollPosition(nil, in: held, updateImmediately: false)
        } else if let key, let top = rows.rowTop(key: key), abs(top - anchor.offset) < 1 {
            view.setScrollPosition(nil, in: held, updateImmediately: false)
        } else if gone || pinnedToEnd {
            view.setScrollPosition(nil, in: held, updateImmediately: false)
        }
    }

    @discardableResult
    private func syncStickyAvatars(holding anchor: LoomView.LoomScrollPosition?) -> Bool {
        heldDocumentOffset = anchor.flatMap(heldOffset)
        defer { heldDocumentOffset = nil }
        return syncStickyAvatars()
    }

    func merge(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable? = nil) {
        if revealed == nil, transition.deleted.isEmpty, transition.inserted.isEmpty, transition.updated.isEmpty, case .keep = transition.scroll {
            return
        }
        if NewsFeedList.defersMomentumMerges, revealed == nil, transition.scroll.keepsPosition, !momentumMerges.isEmpty || (isMoving && touchesShownRows(transition)) {
            momentumMerges.append(transition)
            NewsFeedTrace.log("\(scrollId) merge waits for the scroll to settle, \(momentumMerges.count) waiting")
            scheduleMomentumCheck()
            return
        }
        applyMerge(transition, revealing: revealed, label: "merge")
    }

    func mergeKeepingTop(_ transitions: [NewsFeedUpdate], line: CGFloat? = nil) {
        let changes = transitions.filter { !($0.deleted.isEmpty && $0.inserted.isEmpty && $0.updated.isEmpty) }
        guard let last = changes.last else { return }
        if isParked || isRestoring || isUnloaded {
            for transition in changes {
                merge(transition)
            }
            return
        }
        var preset: LoomView.LoomScrollPosition?
        if documentOffset.y > 0.5, let line, let index = offsets.indices.first(where: { $0 < allItems.count && offsets[$0] + allItems[$0].height > documentOffset.y + line }),
           let key = rows.key(of: allItems[index]) {
            let item = allItems[index]
            let top = offsets[index] - documentOffset.y
            let fraction = min(1, max(0, (line - top) / max(1, item.height)))
            let height = changes.flatMap(\.updated).last(where: { $0.1.stableId == item.stableId })?.1.height ?? item.height
            if !changes.contains(where: { change in change.deleted.contains(index) }) {
                preset = LoomView.LoomScrollPosition(key: .int(key), offset: line - fraction * height)
            }
        }
        if preset == nil, documentOffset.y > 0.5, let item = topVisibleItem(), let index = indices[item.stableId], index < offsets.count, let key = rows.key(of: item) {
            preset = LoomView.LoomScrollPosition(key: .int(key), offset: offsets[index] - documentOffset.y)
        }
        noteProgrammaticScroll("merge kept top")
        NewsFeedTrace.section("merge") { applyMergeNow(last, revealing: nil, label: "merge kept top \(changes.count)", preset: preset, applyingFirst: Array(changes.dropLast())) }
    }

    private var momentumMerges: [NewsFeedUpdate] = []
    private var momentumCheckScheduled = false
    private static let momentumVelocity: CGFloat = 300
    #if LOOM_BENCH
    private static let defersMomentumMerges = ProcessInfo.processInfo.environment["NEWS_MERGE_MOMENTUM"] != "0"
    #else
    private static let defersMomentumMerges = true
    #endif

    private var isMoving: Bool {
        if abs(currentVelocity) > NewsFeedList.momentumVelocity {
            return true
        }
        guard let view, let scroll = feedScroll, let content = view.scrollContentLayers(of: scroll).first else { return false }
        return content.animation(forKey: LoomView.glideAnimationKey) != nil
    }

    private func touchesShownRows(_ transition: NewsFeedUpdate) -> Bool {
        let range = visibleRows()
        guard range.location != NSNotFound else { return false }
        let last = range.location + range.length
        if transition.deleted.contains(where: { $0 < last }) || transition.inserted.contains(where: { $0.0 < last }) {
            return true
        }
        return transition.updated.contains { $0.0 < last && $0.0 < allItems.count && abs(allItems[$0.0].height - $0.1.height) > 0.5 }
    }

    private func scheduleMomentumCheck() {
        guard !momentumCheckScheduled else { return }
        momentumCheckScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.momentumCheckScheduled = false
            guard !self.momentumMerges.isEmpty else { return }
            if self.isMoving {
                self.scheduleMomentumCheck()
                return
            }
            self.applyMomentumMerges()
        }
    }

    private func applyMomentumMerges() {
        let waiting = momentumMerges
        momentumMerges = []
        for transition in waiting {
            applyMerge(transition, revealing: nil, label: "merge after scroll")
        }
    }

    private func applyMerge(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable?, label: String) {
        if isParked {
            NewsFeedTrace.section("park") { park(transition) }
            return
        }
        if revealed == nil, NewsFeedTrace.section("headers", { patchHeaders(transition) }) {
            return
        }
        NewsFeedTrace.section("merge") { applyMergeNow(transition, revealing: revealed, label: label) }
    }

    private func patchHeaders(_ transition: NewsFeedUpdate) -> Bool {
        guard headersOnly, !isUnloaded, !isTornDown else { return false }
        guard !transition.deleted.isEmpty || !transition.inserted.isEmpty || !transition.updated.isEmpty else { return true }
        if isRestoring {
            endHeaderRestore()
        }
        let patched = rows.patchHeaderStubs(count: allItems.count, deleted: transition.deleted, inserted: transition.inserted, updated: transition.updated)
        applyStructure(transition)
        recomputeOffsets()
        let updated = Value.list(patched ?? NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) })
        if updated != keys {
            keys = updated
            publish?(keys)
        }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("\(scrollId) headers \(patched == nil ? "rebuilt" : "patched") deleted \(transition.deleted.count) inserted \(transition.inserted.count) updated \(transition.updated.count) rows \(allItems.count)")
        }
        return true
    }

    private func endHeaderRestore() {
        if restoreHeld, let view, let held = feedScroll {
            view.setScrollPosition(nil, in: held, updateImmediately: false)
        }
        restoreHeld = false
        isRestoring = false
        restoreAnchor = nil
        restoreOffset = nil
    }

    private func applyStructure(_ transition: NewsFeedUpdate) {
        var items = allItems
        for index in transition.deleted.sorted(by: >) where index < items.count {
            items.remove(at: index)
        }
        for (index, item) in transition.inserted.sorted(by: { $0.0 < $1.0 }) {
            items.insert(item, at: min(index, items.count))
        }
        for (index, item) in transition.updated where index < items.count {
            items[index] = item
        }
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
           let item = topVisibleItem(), let index = indices[item.stableId], index < offsets.count {
            parkedAnchor = (item.stableId, offsets[index] - documentOffset.y)
        }
        switch transition.scroll {
        case .top, .bottom:
            parkedLanding = transition.scroll
            parkedAnchor = nil
        case .keep, .saveVisible:
            break
        }
        applyStructure(transition)
        recomputeOffsets()
        parkedMerges += 1
        scheduleParkedApply()
    }

    private var parkedApplyScheduled = false

    private func scheduleParkedApply() {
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
            if isRestoring {
                endHeaderRestore()
            }
            parkedMerges = 0
            parkedLanding = nil
            parkedAnchor = nil
            republishPending = false
            let updated = Value.list(NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) })
            recomputeOffsets()
            if updated != keys {
                keys = updated
                NewsFeedTrace.section("publish") { publish?(keys) }
            }
            return
        }
        let count = parkedMerges
        let landing = parkedLanding ?? .keep
        var anchor: LoomView.LoomScrollPosition?
        if parkedLanding == nil, let saved = parkedAnchor, let item = item(stableId: saved.id), let key = rows.key(of: item) {
            anchor = LoomView.LoomScrollPosition(key: .int(key), offset: saved.offset)
        }
        parkedMerges = 0
        parkedLanding = nil
        parkedAnchor = nil
        republishPending = false
        rows.eagerBudget = 0
        NewsFeedTrace.section("merge") {
            applyMergeNow(NewsFeedUpdate(deleted: [], inserted: [], updated: [], scroll: landing), revealing: nil, label: "wake parked \(count)", preset: anchor)
        }
        rows.eagerBudget = NewsFeedRows.recordBudget
        settleUntil = CACurrentMediaTime() + NewsFeedList.settleAfterWake
    }

    private func changesHeights(_ transition: NewsFeedUpdate) -> Bool {
        guard transition.deleted.isEmpty, transition.inserted.isEmpty else { return true }
        for (index, item) in transition.updated {
            guard index < allItems.count else { return true }
            if abs(allItems[index].height - item.height) > 0.5 {
                return true
            }
        }
        return false
    }

    private static func restoresPanelPosts(_ changes: [NewsFeedUpdate], items: [NewsRow]) -> Bool {
        var panels = Set<String>()
        for change in changes {
            for index in change.deleted where index < items.count {
                if let panel = items[index] as? NewsPostFeedbackRowItem { panels.insert(panel.post.identity) }
            }
        }
        guard !panels.isEmpty else { return false }
        return changes.contains { change in change.inserted.contains { ($0.1 as? NewsPostRowItem).map { panels.contains($0.post.identity) } ?? false } }
    }

    private func applyMergeNow(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable?, label: String, preset: LoomView.LoomScrollPosition? = nil, applyingFirst earlier: [NewsFeedUpdate] = []) {
        jumpProbe?.begin("\(label) \(transition.scroll)")
        defer { jumpProbe?.end() }
        if jumpProbe != nil {
            noteMergeForJumps(earlier + [transition], preset: preset)
        }
        var anchor: LoomView.LoomScrollPosition?
        let offsetBefore = documentOffset.y
        if isRestoring || isUnloaded {
            NewsFeedTrace.log("\(scrollId) unload restore live landed rows \(transition.inserted.count) held \(restoreHeld)")
            noteProgrammaticScroll("restore landing")
        }
        let restoresPosts = NewsFeedList.restoresPanelPosts(earlier + [transition], items: allItems)
        let releasesRestoreHold = restoreHeld
        let reading = isRestoring ? restoreReading : nil
        restoreReading = nil
        restoreHeld = false
        isRestoring = false
        isUnloaded = false
        restoreAnchor = nil
        restoreOffset = nil
        NewsFeedTrace.section("hold") {
            if let reading, let view, let held = feedScroll,
               let row = (transition.inserted + transition.updated).first(where: { $0.1.stableId == reading.stableId })?.1 ?? item(stableId: reading.stableId),
               let key = rows.key(of: row) {
                let position = LoomView.LoomScrollPosition(key: .int(key), offset: reading.top(height: row.height))
                anchor = position
                view.setScrollPosition(position, in: held, updateImmediately: false)
            } else if let preset, let view, let held = feedScroll {
                anchor = preset
                view.setScrollPosition(preset, in: held, updateImmediately: false)
            } else if revealed != nil || (holdsVisibleRows(transition.scroll) && changesHeights(transition)) {
                anchor = holdScrollPosition(revealing: revealed)
            }
        }
        if let anchor, NewsFeedTrace.enabled {
            noteProgrammaticScroll("\(label) anchor \(anchor.key) \(anchor.offset)")
        }
        NewsFeedTrace.section("structure") {
            for change in earlier {
                applyStructure(change)
            }
            applyStructure(transition)
            updateFillingRows(remeasure: false)
        }
        let items = allItems
        let measureWidth = frame.width
        let remeasured = (earlier + [transition]).reduce(0) { total, change in total + (change.inserted + change.updated).reduce(0) { $0 + ($1.1.width != measureWidth ? 1 : 0) } }
        let rowsStarted = CACurrentMediaTime()
        rows.buildRange = NewsFeedTrace.section("range") { mergeBuildRange(items: items, scroll: transition.scroll, anchor: anchor) }
        rows.viewportRange = rows.buildRange.map { range in
            let top = (range.lowerBound + range.upperBound) / 2 - frame.height / 2
            return top ..< top + frame.height
        }
        rows.keepRange = rows.buildRange.flatMap { keepRange(top: ($0.lowerBound + $0.upperBound) / 2 - frame.height / 2) }
        rows.headKeep = frame.height
        let previousKeys = keys
        keys = .list(NewsFeedTrace.section("records") { rows.update(items, width: frame.width) })
        relieveAllocatorAfterRelease()
        publishedWidth = frame.width
        recomputeOffsets()
        if !headersOnly || keys != previousKeys {
            NewsFeedTrace.section("publish") { publish?(keys) }
        }
        NewsFeedTrace.section("sticky") { syncStickyAvatars(holding: anchor) }
        let layoutStarted = CACurrentMediaTime()
        if restoresPosts {
            NewsFeedTrace.log("\(scrollId) merge restores a hidden post: no appear fade")
        }
        NewsFeedTrace.section("layout") { view?.updateNow(quietAppears: restoresPosts) }
        let layoutEnded = CACurrentMediaTime()
        NewsFeedTrace.section("land") {
            observeLiveScroll()
            if let anchor {
                releaseIfPlaced(anchor)
            } else {
                if releasesRestoreHold, let view, let held = feedScroll {
                    view.setScrollPosition(nil, in: held, updateImmediately: false)
                }
                scroll(to: transition.scroll)
            }
        }
        NewsFeedTrace.log("\(label) \(scrollId)\(headersOnly ? " header list" : "") \(transition.scroll) deleted \(transition.deleted.count) inserted \(transition.inserted.count) updated \(transition.updated.count) anchor \(anchor.map { "\($0.key) \($0.offset)" } ?? "none") offset \(offsetBefore) -> \(documentOffset.y) rows \(allItems.count) remeasured \(remeasured) records \(String(format: "%.2f", (layoutStarted - rowsStarted) * 1000)) ms layout \(String(format: "%.2f", (layoutEnded - layoutStarted) * 1000)) ms")
        if documentOffset.y != lastOffset {
            didScroll()
        } else {
            lastRange = visibleRows()
            if anchor != nil {
                refreshStickyAvatars()
            }
        }
        watchPlacement()
        reportVisiblePlaceholders()
        updatePrefetch()
        scheduleFill()
    }

    private func noteMergeForJumps(_ changes: [NewsFeedUpdate], preset: LoomView.LoomScrollPosition?) {
        let first = visibleRows().location
        let shown = first == NSNotFound ? 0 : first
        var parts: [String] = []
        for change in changes {
            let deletedAbove = change.deleted.filter { $0 < shown && $0 < allItems.count }.map { "\(allItems[$0].stableId) \(Int(allItems[$0].height))" }
            let insertedAbove = change.inserted.filter { $0.0 <= shown }.map { "\($0.1.stableId) \(Int($0.1.height))" }
            let resized = change.updated.filter { $0.0 < allItems.count && abs(allItems[$0.0].height - $0.1.height) > 0.5 }.map { "\($0.0 < shown ? "above " : "")\($0.1.stableId) \(Int(allItems[$0.0].height))->\(Int($0.1.height))" }
            parts.append("del \(change.deleted.count) ins \(change.inserted.count) upd \(change.updated.count)\(deletedAbove.isEmpty ? "" : " deleted above [\(deletedAbove.prefix(4).joined(separator: ", "))]")\(insertedAbove.isEmpty ? "" : " inserted above [\(insertedAbove.prefix(4).joined(separator: ", "))]")\(resized.isEmpty ? "" : " resized [\(resized.prefix(4).joined(separator: ", "))]")")
        }
        newsJumpNote("\(scrollId) merge first shown \(shown) \(preset.map { "preset \($0.key) \(Int($0.offset)) " } ?? "")\(parts.joined(separator: " | "))")
    }

    private(set) var lastModeSwitch: (ms: Double, built: Int, offsetDelta: CGFloat, at: CFTimeInterval, records: Double, flush: Double, layout: Double, render: Double, created: Int)?
    var otherMode: NewsReaderShadow?

    func switchMode(_ transition: NewsFeedUpdate, anchor: NewsFeedModeAnchor?) {
        if !momentumMerges.isEmpty {
            applyMomentumMerges()
        }
        guard !isParked, !isRestoring, !isUnloaded, let view, let scroll = feedScroll, frame.height > 0, offsets.count == allItems.count,
              transition.deleted.isEmpty, transition.inserted.isEmpty else {
            merge(transition)
            return
        }
        jumpProbe?.begin("mode switch")
        defer { jumpProbe?.end() }
        let started = CACurrentMediaTime()
        let height = frame.height
        let offsetBefore = documentOffset.y
        let oldTops = offsets
        let oldHeights = allItems.map(\.height)
        rows.beginModeSwitch()
        lastSwitchAnchor = anchor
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
            let maxTop = max(0, insets.top + totalHeight + insets.bottom - height)
            top = min(max(0, offsets[index] - screenTop + insets.top), maxTop)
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
                let morphs = index == pivot
                let startTop = morphs ? oldPivot : newTop + (index < pivot ? above : below)
                let startHeight = morphs ? oldHeights[index] : newHeight
                guard min(startTop, newTop) < height, max(startTop + startHeight, newTop + newHeight) > 0 else { continue }
                lower = min(lower, offsets[index])
                upper = max(upper, offsets[index] + newHeight)
            }
        }
        if lower > upper {
            lower = top
            upper = top + height
        }
        rows.buildRange = lower ..< upper
        rows.viewportRange = lower ..< upper
        rows.keepRange = keepRange(top: top)
        rows.headKeep = height
        let built = rows.recordsBuilt
        let recordsStarted = CACurrentMediaTime()
        rows.eagerBudget = 0
        switchRanges = (lower ..< upper, lower ..< upper)
        keys = .list(NewsFeedTrace.section("records") { rows.update(allItems, width: frame.width) })
        let recordsMs = (CACurrentMediaTime() - recordsStarted) * 1000
        let layersBefore = view.metrics.createdLayers
        publishedWidth = frame.width
        recomputeOffsets()
        NewsFeedTrace.section("publish") { publish?(keys) }
        NewsFeedTrace.section("sticky") { syncStickyAvatars(holding: position) }
        switchRanges = nil
        rows.eagerBudget = NewsFeedRows.recordBudget
        if let position {
            view.anchorNextUpdate(position, in: scroll)
        }
        shiftingProgrammatically = true
        NewsFeedTrace.section("layout") { view.updateNow(movingRows: NewsMorphMotion.modeDuration) }
        shiftingProgrammatically = false
        absorbProgrammaticShift()
        settleUntil = max(settleUntil, CACurrentMediaTime() + NewsMorphMotion.modeDuration)
        lastEvictionTop = documentOffset.y + insets.top
        let elapsed = (CACurrentMediaTime() - started) * 1000
        let metrics = view.metrics
        lastModeSwitch = (elapsed, rows.recordsBuilt - built, documentOffset.y - offsetBefore, CACurrentMediaTime(), recordsMs, metrics.lastFlush, metrics.lastLayout, metrics.lastRender, metrics.createdLayers - layersBefore)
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

    private var layoutRevision = 0

    private func correctHeightDrift() {
        guard rows.takeHeightChange() else {
            newsJumpNote("\(scrollId) offsets skip")
            return
        }
        recomputeOffsets()
        NewsFeedTrace.log("\(scrollId) height drift corrected")
    }

    private func syncOffsetsIfNeeded() {
        if offsets.count != allItems.count {
            recomputeOffsets()
        } else {
            correctHeightDrift()
        }
    }

    private func recomputeOffsets() {
        _ = rows.takeHeightChange()
        var y: CGFloat = 0
        var changed = offsets.count != allItems.count
        if !changed {
            for index in allItems.indices {
                if offsets[index] != y {
                    changed = true
                    offsets[index] = y
                }
                y += allItems[index].height
            }
            if totalHeight != y {
                changed = true
            }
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
        DispatchQueue.main.async { [weak self] in
            self?.recomputeOffsets()
        }
    }

    func remeasureOffscreenRows() {
        jumpProbe?.begin("remeasure")
        defer { jumpProbe?.end() }
        let anchor = holdScrollPosition()
        updateFillingRows(remeasure: false)
        let rowsChanged = applyRows()
        if syncStickyAvatars(holding: anchor) || rowsChanged || anchor != nil {
            view?.updateNow()
        }
        if let anchor {
            releaseIfPlaced(anchor)
        }
        if documentOffset.y != lastOffset {
            didScroll()
        } else if anchor != nil {
            refreshStickyAvatars()
        }
        watchPlacement()
        reportVisiblePlaceholders()
        scheduleFill()
    }

    private func didScroll() {
        jumpProbe?.scrollStep(applying: view?.isApplyingScroll ?? false)
        NewsFeedTrace.section("scroll") { scrolledNow() }
        jumpProbe?.scrollWorkEnded()
    }

    private var holdCatchUpScheduled = false

    func realize(documentRange: Range<CGFloat>) {
        guard !allItems.isEmpty, offsets.count == allItems.count else { return }
        var wanted: [Int] = []
        for (index, item) in allItems.enumerated() where item is NewsPostRowItem {
            let rowTop = offsets[index]
            guard rowTop < documentRange.upperBound, rowTop + item.height > documentRange.lowerBound, let key = rows.key(of: item) else { continue }
            wanted.append(key)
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
        keys = .list(realized)
        NewsFeedTrace.section("publish") { publish?(keys) }
        if coalesced {
            NewsViewUpdates.shared.request(view)
        } else {
            NewsFeedTrace.section("layout") { view?.updateNow() }
        }
    }

    func realize(around index: Int, before: CGFloat, after: CGFloat) {
        guard index >= 0, index < allItems.count else { return }
        var wanted: [Int] = []
        var covered: CGFloat = 0
        var cursor = index
        while cursor < allItems.count, covered < after {
            let item = allItems[cursor]
            covered += item.height
            if item is NewsPostRowItem, let key = rows.key(of: item) {
                wanted.append(key)
            }
            cursor += 1
        }
        covered = 0
        cursor = index - 1
        while cursor >= 0, covered < before {
            let item = allItems[cursor]
            covered += item.height
            if item is NewsPostRowItem, let key = rows.key(of: item) {
                wanted.append(key)
            }
            cursor -= 1
        }
        guard !wanted.isEmpty else { return }
        realize(keys: wanted, reason: "band")
    }

    @discardableResult
    func realizeLandedStubs() -> (stubs: Int, stale: Int) {
        jumpProbe?.begin("landed stubs")
        defer { jumpProbe?.end() }
        guard let view, let scroll = feedScroll, let list = view.runtime.lazyForEaches.first(where: { NewsFeedList.isInside($0, scroll) }), let slots = list.lazyRows else { return (0, 0) }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        guard offsets.count == slots.count, heights.count == slots.count else { return (0, 0) }
        let parent = list.layoutParent?.frame.minY ?? 0
        let top = scroll.scrollOffset.y - scroll.frame.height / 2
        let bottom = scroll.scrollOffset.y + scroll.frame.height * 1.5
        let stubbed = rows.stubbedKeys
        var stubs: [Int] = []
        var stale: [Int] = []
        for index in offsets.indices {
            let rowTop = offsets[index] + parent
            guard rowTop < bottom, rowTop + heights[index] > top, heights[index] > 0.5, let row = slots[index], let key = NewsFeedRows.rowKey(elementId: row.style.id) else { continue }
            if stubbed.contains(key) {
                stubs.append(key)
            } else if row.children.isEmpty, rows.row(forKey: key) is NewsPostRowItem {
                stale.append(key)
            }
        }
        if !stubs.isEmpty {
            realize(keys: stubs, reason: "visible stubs")
        }
        if !stale.isEmpty, let refreshed = rows.refresh(keys: stale) {
            keys = .list(refreshed)
            publish?(keys)
            view.updateNow()
        }
        return (stubs.count, stale.count)
    }

    func laidOutTop(index: Int) -> CGFloat? {
        guard index >= 0, index < allItems.count, let view, let scroll = feedScroll, let key = rows.key(of: allItems[index]),
              let list = view.runtime.lazyForEaches.first(where: { NewsFeedList.isInside($0, scroll) }),
              let row = view.runtime.lazyIndex(of: .int(key), in: list, hint: index) else { return nil }
        let offsets = list.rowOffsets
        guard row < offsets.count else { return nil }
        return offsets[row] + (list.layoutParent?.frame.minY ?? 0)
    }

    func unrealizedVisibleRows() -> Int {
        guard let view, let scroll = feedScroll, let list = view.runtime.lazyForEaches.first(where: { NewsFeedList.isInside($0, scroll) }), let slots = list.lazyRows else { return 0 }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        let parent = list.layoutParent?.frame.minY ?? 0
        let top = scroll.scrollOffset.y
        let bottom = top + scroll.frame.height
        var missing = 0
        for index in offsets.indices where index < slots.count && index < heights.count {
            let rowTop = offsets[index] + parent
            guard rowTop < bottom, rowTop + heights[index] > top, heights[index] > 0.5 else { continue }
            if slots[index] == nil {
                missing += 1
            }
        }
        return missing
    }

    @discardableResult
    func renderUnrenderedVisibleRows() -> Int {
        guard let view, let scroll = feedScroll, let list = view.runtime.lazyForEaches.first(where: { NewsFeedList.isInside($0, scroll) }), let slots = list.lazyRows else { return 0 }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        guard offsets.count == slots.count, heights.count == slots.count else { return 0 }
        let parent = list.layoutParent?.frame.minY ?? 0
        let top = scroll.scrollOffset.y
        let bottom = top + scroll.frame.height
        var repaired = 0
        for index in offsets.indices {
            let rowTop = offsets[index] + parent
            guard rowTop < bottom, rowTop + heights[index] > top, heights[index] > 0.5, let row = slots[index], !NewsFeedList.hasRender(row) else { continue }
            row.invalidateLayout()
            repaired += 1
        }
        if repaired > 0 {
            view.updateNow()
        }
        return repaired
    }

    private static func isInside(_ element: Element, _ ancestor: Element) -> Bool {
        var current = element.layoutParent
        while let candidate = current {
            if candidate === ancestor {
                return true
            }
            current = candidate.layoutParent
        }
        return false
    }

    private static func hasRender(_ element: Element) -> Bool {
        if element.renderObject != nil {
            return true
        }
        for child in element.children where hasRender(child) {
            return true
        }
        return false
    }

    private func realizeVisibleStubs() {
        let height = frame.height
        let stubbed = rows.stubbedKeys
        guard !headersOnly, !stubbed.isEmpty, height > 0, !allItems.isEmpty, offsets.count == allItems.count else { return }
        let top = documentOffset.y + insets.top
        let bottom = top + height + insets.top
        var index = firstRow(endingAfter: top - insets.top)
        var visible: [Int] = []
        while index < allItems.count, offsets[index] < bottom {
            if let key = rows.key(of: allItems[index]), stubbed.contains(key) {
                visible.append(key)
            }
            index += 1
        }
        guard !visible.isEmpty else { return }
        realize(keys: visible, reason: "visible", coalesced: true)
    }

    func holdWork(until time: CFTimeInterval) {
        settleUntil = max(settleUntil, time)
        guard !holdCatchUpScheduled else { return }
        holdCatchUpScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, settleUntil - CACurrentMediaTime())) { [weak self] in
            self?.endHold()
        }
    }

    private func endHold() {
        let remaining = settleUntil - CACurrentMediaTime()
        if remaining > 0.001 {
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                self?.endHold()
            }
            return
        }
        holdCatchUpScheduled = false
        didScroll()
    }

    private var isHoldingWork: Bool {
        holdCatchUpScheduled && CACurrentMediaTime() < settleUntil
    }

    private func absorbProgrammaticShift() {
        let offset = documentOffset.y
        if let sample = lastScrollSample {
            lastScrollSample = (sample.time, sample.offset + offset - lastOffset)
        }
        lastOffset = offset
    }

    private func scrolledNow(sampling: Bool = true) {
        if shiftingProgrammatically {
            absorbProgrammaticShift()
            return
        }
        if sampling {
            sampleVelocity()
        }
        if isHoldingWork {
            syncOffsetsIfNeeded()
            lastOffset = documentOffset.y
            return
        }
        scheduleIdleEviction()
        rows.leadsDown = currentVelocity >= 0
        realizeVisibleStubs()
        reportVisiblePlaceholders()
        scheduleFill()
        syncOffsetsIfNeeded()
        updatePrefetch()
        refreshStickyAvatars()
        observeLiveScroll()
        for listener in scrollListeners {
            listener()
        }
        let range = visibleRows()
        if !NSEqualRanges(range, lastRange) {
            lastRange = range
            for listener in rangeListeners {
                listener()
            }
        }
        let offset = documentOffset.y
        if abs(offset - lastOffset) > frame.height * 2, !shiftingProgrammatically, !isHoldingWork, count > 0 {
            let now = CACurrentMediaTime()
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
        let edge: Edge?
        if down, allItems.count - (range.location + range.length) <= required {
            edge = .bottom
        } else if up, range.location <= required {
            edge = .top
        } else {
            edge = nil
        }
        guard let edge else { return }
        let now = CACurrentMediaTime()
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
        if let liveObserver {
            liveObserver.view.removeLiveScrollObserver(liveObserver.id)
        }
        let id = view.addLiveScrollObserver { [weak self] element, started in
            guard let self, element.style.id == self.scrollId else { return }
            if started {
                self.userScrollUntil = .infinity
                self.userScrollStarted = CACurrentMediaTime()
                self.cancelRestoreHoldForUser()
                self.liveStarted.forEach { $0() }
            } else {
                self.userScrollUntil = CACurrentMediaTime() + NewsFeedList.userMomentumWindow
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

    func top(height: CGFloat) -> CGFloat {
        screenTop ?? line - fraction * height
    }

    func moved(by dy: CGFloat) -> NewsFeedModeAnchor {
        NewsFeedModeAnchor(stableId: stableId, screenTop: screenTop.map { $0 + dy }, line: line + dy, fraction: fraction)
    }
}
