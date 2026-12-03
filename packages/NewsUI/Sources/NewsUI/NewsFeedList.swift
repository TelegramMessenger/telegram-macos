import Cocoa
import InputDataUI
import LoomCore
import LoomUI

final class NewsLoomSurface {
    weak var view: LoomView?

    var bounds: NSRect {
        view?.bounds ?? .zero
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

    init(scope: Int, scrollId: String, surface: NewsLoomSurface) {
        self.rows = NewsFeedRows(scope: scope, scrollId: scrollId)
        self.scrollId = scrollId
        self.surface = surface
        rows.scrolled = { [weak self] in
            self?.didScroll()
        }
        rows.republish = { [weak self] in
            self?.republishRows()
        }
        rows.galleryMoved = { [weak self] in
            self?.refreshStickyAvatars()
        }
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

    func republishRows() {
        recomputeOffsets()
        let rowsChanged = applyRows()
        let stickyChanged = syncStickyAvatars()
        if rowsChanged || stickyChanged {
            view?.updateNow()
        }
    }

    private func applyRows() -> Bool {
        let updated = Value.list(rows.update(allItems, width: frame.width))
        publishedWidth = frame.width
        recomputeOffsets()
        guard updated != keys else { return false }
        keys = updated
        publish?(keys)
        return true
    }

    @discardableResult
    private func syncStickyAvatars() -> Bool {
        recomputeOffsets()
        let change = placeStickyAvatars(rebuildsOverlay: true)
        var changed = change.overlay
        if change.rows, applyRows() {
            changed = true
        }
        return changed
    }

    private func placeStickyAvatars(rebuildsOverlay: Bool = false) -> NewsStickyAvatarCoordinator.Change {
        return sticky.update(items: allItems, viewportTop: (heldDocumentOffset ?? documentOffset.y) + insets.top, viewportInset: insets.top, viewportHeight: frame.height, rebuildsOverlay: rebuildsOverlay)
    }

    private func refreshStickyAvatars() {
        let change = placeStickyAvatars()
        guard change.any else { return }
        if change.rows {
            _ = applyRows()
        }
        view?.updateNow()
    }

    func playLens(stableIds: [AnyHashable], delay: Double, stagger: Double) {
        let indices = Set(stableIds.compactMap { item(stableId: $0)?.index }).sorted()
        let visibleHeight = frame.height
        var runs: [[Int]] = []
        for index in indices where rectOf(index: index).minY < visibleHeight {
            if let last = runs.last?.last, last + 1 == index {
                runs[runs.count - 1].append(index)
            } else {
                runs.append([index])
            }
        }
        rows.markFresh(runs.map { $0.compactMap { item(at: $0) } }, now: CACurrentMediaTime(), delay: delay, stagger: stagger)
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
        return surface.bounds
    }

    func viewAttached() {
        rows.view = view
        observeLiveScroll()
    }

    var contentInsets: NSEdgeInsets {
        get { insets }
        set {
            guard newValue.top != insets.top || newValue.bottom != insets.bottom else { return }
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
        let top = documentOffset.y - inset
        let bottom = documentOffset.y + frame.height + inset
        var first: Int?
        var last = -1
        for index in allItems.indices {
            let minY = offsets[index]
            let maxY = minY + allItems[index].height
            if maxY <= top { continue }
            if minY >= bottom { break }
            if first == nil { first = index }
            last = index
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

    private func holdScrollPosition(revealing revealed: AnyHashable? = nil) -> LoomView.LoomScrollPosition? {
        guard let view, let held = feedScroll else { return nil }
        let anchor: LoomView.LoomScrollPosition?
        if let revealed, let item = item(stableId: revealed), let key = rows.key(of: item) {
            anchor = LoomView.LoomScrollPosition(key: .int(key), offset: insets.top)
        } else if let item = topVisibleItem(), let key = rows.key(of: item), let top = rows.rowTop(key: key) {
            anchor = LoomView.LoomScrollPosition(key: .int(key), offset: top)
        } else {
            anchor = view.scrollPosition(of: held)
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
        var anchor: LoomView.LoomScrollPosition?
        let offsetBefore = documentOffset.y
        if revealed != nil || holdsVisibleRows(transition.scroll) {
            anchor = holdScrollPosition(revealing: revealed)
        }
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
        indices = [:]
        for (index, item) in items.enumerated() {
            item.index = index
            indices[item.stableId] = index
        }
        updateFillingRows(remeasure: false)
        keys = .list(rows.update(items, width: frame.width))
        publishedWidth = frame.width
        recomputeOffsets()
        publish?(keys)
        syncStickyAvatars(holding: anchor)
        view?.updateNow()
        observeLiveScroll()
        if let anchor {
            releaseIfPlaced(anchor)
        } else {
            scroll(to: transition.scroll)
        }
        NewsFeedTrace.log("merge \(transition.scroll) deleted \(transition.deleted.count) inserted \(transition.inserted.count) updated \(transition.updated.count) anchor \(anchor.map { "\($0.key) \($0.offset)" } ?? "none") offset \(offsetBefore) -> \(documentOffset.y) rows \(allItems.count)")
        if documentOffset.y != lastOffset {
            didScroll()
        } else {
            lastRange = visibleRows()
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

    private func recomputeOffsets() {
        var y: CGFloat = 0
        offsets = allItems.map { item in
            defer { y += item.height }
            return y
        }
        totalHeight = y
    }

    func layoutChanged() {
        updateFillingRows()
        DispatchQueue.main.async { [weak self] in
            self?.recomputeOffsets()
        }
    }

    func remeasureOffscreenRows() {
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
        }
    }

    private func didScroll() {
        recomputeOffsets()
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

    private func observeLiveScroll() {
        guard !liveStarted.isEmpty, let view, liveObserver?.view !== view else { return }
        if let liveObserver {
            liveObserver.view.removeLiveScrollObserver(liveObserver.id)
        }
        let id = view.addLiveScrollObserver { [weak self] element, started in
            guard let self, element.style.id == self.scrollId else { return }
            if started {
                self.liveStarted.forEach { $0() }
            } else {
                self.liveEnded.forEach { $0() }
            }
        }
        liveObserver = (view, id)
    }
}
