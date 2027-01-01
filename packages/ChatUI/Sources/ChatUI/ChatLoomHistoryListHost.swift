import Foundation
import HostedRows
import PlatformServices; import FoundationUtils
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import InputDataUI
import ChatHistoryPosition
import TelegramTheme

final class ChatLoomHistoryListHost: ChatLoomHistorySurface {
    let list: ChatLoomHistoryList
    let model: ChatLoomHistoryModel
    var pins: ChatHistoryPins { list.pins }
    private var pendingDrawnResize = false
    private var drawnWidth: ChatLoomHistoryList.DrawnWidth
    private var completedDrawnMeasurement: ChatLoomHistoryList.DrawnWidth?
    private var refreshingDrawnRows = false
    private var scheduledDrawnRefresh = false
    private var scrollGeneration = 0
    let motion = LoomRowMotion(policy: .chatHistory)
    private var quiet = 0
    private var documentFrame: NSRect = .zero
    private var lastViewportSize: NSSize
    var motionChanged: ((Bool) -> Void)?
    private var appliedScrollObserver: Int?
    private let metricsDisposable = MetaDisposable()

    init?(model: ChatLoomHistoryModel, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, bubbleShape: ChatLoomBubbleShape, drawnOptions: ChatLoomDrawnRows.Options = .init(measures: true)) {
        let frame = model.viewportFrame
        guard let list = ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: bubbleShape, drawnOptions: drawnOptions) else { return nil }
        let viewport = list.view
        self.list = list
        self.model = model
        self.drawnWidth = .init(points: frame.width, epoch: 0, isSettled: true)
        self.lastViewportSize = frame.size
        viewport.autoresizingMask = []
        model.attachViewport(viewport)
        viewport.addLiveScrollObserver { [weak self] _, started in
            self?.model.surfaceLiveScroll(started: started)
            self?.motionChanged?(started)
        }
        list.onScroll = { [weak self] in
            guard let self, self.quiet == 0 else { return }
            self.model.surfaceDidScroll()
        }
        list.republishMeasured = { [weak self] in
            guard let self else { return false }
            self.republishMeasuredRows()
            return true
        }
        appliedScrollObserver = viewport.addScrollObserver { [weak self] _ in
            guard let self else { return }
            self.model.surfaceDidApplyScroll(withinRows: self.surfaceView.scrollAppliedWithinListWindow)
        }
        model.surface = self
        metricsDisposable.set((ChatHistoryMetrics.changes |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self else { return }
            self.model.reloadData()
            self.pins.photos.metricsChanged()
        }))
    }

    deinit {
        metricsDisposable.dispose()
        list.interaction.native?.historyDetached()
        if let appliedScrollObserver { surfaceView.removeScrollObserver(appliedScrollObserver) }
        if model.surface === self {
            model.surface = nil
        }
        list.view.removeFromSuperview()
    }

    var surfaceView: LoomView { list.view }

    var surfaceSyncsWidthLayout: Bool { true }

    func surfaceDidEndLiveResize() {
        scheduleDrawnRefresh()
    }

    func holdContent(_ motion: Value?, while resize: () -> Void) {
        let top = surfaceContentTop, height = list.view.frame.height
        resize()
        guard case let .record(slide)? = motion, let duration = slide["duration"]?.asFiniteDouble, list.view.frame.height != height, let top, let next = surfaceContentTop else { return }
        list.view.slideViewport(by: top - next, duration: duration, timing: .curve(slide["curve"]?.asString.flatMap(PlatformCurve.init) ?? .easeOut))
    }

    private var mountedScrollDocument: PlatformHost? {
        list.scrollElement.flatMap { surfaceView.mountedMediaDocument(for: $0) }
    }

    var surfaceDocumentCoordinates: ChatHistoryDocumentCoordinates? {
        mountedScrollDocument.map { ChatHistoryDocumentCoordinates(container: $0, documentFrame: documentFrame) }
    }

    var surfaceContentTop: CGFloat? {
        guard let scroll = list.scrollElement else { return nil }
        if list.order.count == model.count, abs(model.listHeight + scroll.contentInsetTop + scroll.contentInsetBottom - scroll.contentSize.height) > 0.5,
           let row = surfaceView.scrollPosition(of: scroll), case let .int(key) = row.key, let item = list.item(for: key) {
            return row.offset + model.rectOf(item: item).maxY - model.listHeight
        }
        return scroll.contentLead + scroll.contentInsetTop - surfaceView.restingScrollOffset(of: scroll)
    }

    var surfaceDistance: CGFloat? {
        surfaceContentTop.map { model.listHeight + model.contentInsets.bottom - model.frame.height + $0 }
    }

    var surfaceScrollLag: CGFloat {
        list.scrollElement.map { surfaceView.restingScrollOffset(of: $0) - $0.scrollOffset.y } ?? 0
    }

    private func scrollPosition(_ row: ChatHistoryRowPosition) -> LoomView.LoomScrollPosition {
        .init(key: .int(list.key(for: row.item)), offset: row.rowTop)
    }

    private func publish(holding hold: ChatHistoryRowPosition?, _ apply: () -> Void) {
        quiet += 1
        if let hold { surfaceView.setScrollPosition(scrollPosition(hold), updateImmediately: false) }
        apply()
        if hold != nil { surfaceView.setScrollPosition(nil) }
        quiet -= 1
    }

    func surfacePresent(_ items: [HostedRowItem], animated _: Bool, hold: ChatHistoryRowPosition?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        Platform.current.compositor.begin(animated: nil)
        defer { Platform.current.compositor.commit() }
        publish(holding: hold) {
            list.set(newestFirst: items, animated: false, drawnWidth: drawnWidth, inserted: inserted, morphing: morphing)
        }
        #if DEBUG
        if ChatHistoryTrace.enabled, let hold, let scroll = list.scrollElement {
            ChatHistoryTrace.log("loom.present held=\(scrollPosition(hold)) offset=\(scroll.scrollOffset.y) visual=\(surfaceView.visualScrollOffset(of: scroll).y) max=\(scroll.maxScrollOffset)")
        }
        #endif
        scheduleDrawnRefresh()
        calibrateDocumentFrame()
        pins.update()
    }

    func surfaceShow(distance: CGFloat, position: ChatHistoryRowPosition? = nil) {
        guard let scroll = list.scrollElement else { return }
        let target = scroll.clampedScrollOffset(scroll.maxScrollOffset - distance)
        let moving = hasActiveScrollGlide
        guard position != nil || moving || abs(target - scroll.scrollOffset.y) > 0.01 else { return }
        ChatHistoryTrace.log("loom.show target=\(target) from=\(scroll.scrollOffset.y) moving=\(moving)")
        quiet += 1
        if moving {
            scrollGeneration &+= 1
            surfaceView.scrollByUser(scroll, by: 0)
        }
        surfaceView.scroll(scroll, toOffset: target, position: position.map(scrollPosition), animated: false)
        quiet -= 1
        surfaceDidChange()
    }

    func surfaceAnimate(distance: CGFloat, position: ChatHistoryRowPosition? = nil, from start: CGFloat?, duration: Double, timing: PlatformCurve, completion: @escaping (Bool) -> Void) {
        guard let scroll = list.scrollElement else { return completion(false) }
        scrollGeneration &+= 1
        let generation = scrollGeneration
        if let start {
            quiet += 1
            surfaceView.scroll(scroll, toOffset: scroll.maxScrollOffset - start, animated: false)
            quiet -= 1
        }
        let target = scroll.clampedScrollOffset(scroll.maxScrollOffset - distance)
        guard duration > 0, position != nil || abs(target - scroll.scrollOffset.y) > 0.5 || hasActiveScrollGlide else {
            surfaceShow(distance: distance, position: position)
            return completion(true)
        }
        ChatHistoryTrace.log("loom.animate target=\(target) from=\(scroll.scrollOffset.y) duration=\(duration)")
        surfaceView.scroll(scroll, toOffset: target, position: position.map(scrollPosition), animated: true, duration: duration, timing: .curve(timing)) { [weak self] landed in
            completion(self?.scrollGeneration == generation && landed)
        }
    }

    var hasActiveScrollGlide: Bool {
        list.scrollElement.flatMap { surfaceView.scrollFlight(of: $0) } != nil
    }

    func surfaceFreezeScroll() {
        guard hasActiveScrollGlide, let scroll = list.scrollElement else { return }
        ChatHistoryTrace.log("loom.freeze at=\(surfaceView.visualScrollOffset(of: scroll).y) model=\(scroll.scrollOffset.y)")
        scrollGeneration &+= 1
        quiet += 1
        surfaceView.scrollByUser(scroll, by: 0)
        quiet -= 1
        surfaceDidChange()
    }

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {
        pins.hold(animated: range.length > 0)
        motion.begin(view: list.root, removing: removing, reshaping: reshaping, rows: { rows(items, in: range) })
    }

    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) {
        self.motion.end(motion, view: list.root, rows: { rows(items, in: range) })
        calibrateDocumentFrame()
        pins.release(!motion.follows && (motion.slides || motion.resizes) ? .chatHistory : nil)
    }

    private func rows(_ items: [HostedRowItem], in range: NSRange) -> [AnyHashable: Element] {
        list.realizedRows(items[range.location ..< min(items.count, range.location + range.length)], id: \.stableId, key: list.drawnKey)
    }

    func surfaceLayout(frame: NSRect, insets: PlatformEdgeInsets) {
        quiet += 1
        Platform.current.compositor.begin(animated: false)
        defer {
            Platform.current.compositor.commit()
            quiet -= 1
        }
        var changed = lastViewportSize != frame.size
        lastViewportSize = frame.size
        let widthChanged = drawnWidth.points != frame.width
        let items = model.list
        let sync = widthChanged && (!items.isEmpty || !list.order.isEmpty)
        if widthChanged {
            drawnWidth = .init(points: frame.width, epoch: drawnWidth.epoch + 1, isSettled: !sync)
            completedDrawnMeasurement = nil
            pendingDrawnResize = sync
        }
        let prepared = sync ? model.prepareEngineRepublish(cause: .width) : nil
        let structural = surfaceView.structuralAnimation
        surfaceView.structuralAnimation = 0
        publish(holding: prepared?.hold) {
            surfaceView.performPresentationUpdate {
                if sync {
                    self.list.set(newestFirst: items, animated: false, drawnWidth: self.drawnWidth, visibleRange: self.model.isLiveResizing ? self.model.visibleRows() : nil)
                }
                changed = self.list.setInsets(top: insets.top, bottom: insets.bottom) || changed
                if changed { self.surfaceView.updateNow() }
            }
        }
        surfaceView.structuralAnimation = structural
        if let prepared { model.finishEngineRepublish(prepared.decision) }
        if sync {
            scheduleDrawnRefresh()
            pins.update()
        }
        guard changed else { return }
        surfaceDidChange()
    }

    func surfaceReload(_ item: HostedRowItem) {
        list.reload(item)
    }

    func surfaceReload(items: [HostedRowItem]) {
        list.reload(items: items)
    }

    func surfaceDidChange() {
        calibrateDocumentFrame()
    }

    var surfaceAppliesScrollUpdates: Bool { list.root.isApplyingScroll }

    var surfaceLayoutGeneration: Int? { list.root.renderPasses }

    func surfaceDidMeasure(width: CGFloat) {
        guard model.frame.width == width, drawnWidth.points == width else { return }
        completedDrawnMeasurement = .init(points: width, epoch: drawnWidth.epoch, isSettled: true)
        scheduleDrawnRefresh()
    }

    func surfaceIsRealized(_ item: HostedRowItem) -> Bool {
        list.drawnKey(for: item).flatMap(list.realizedRowRect) != nil
    }

    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool {
        list.focusAnimation(item, innerId: innerId, text: text, range: range)
    }

    private func scheduleDrawnRefresh() {
        guard !scheduledDrawnRefresh, !refreshingDrawnRows, !model.isLiveResizing,
              completedDrawnMeasurement != nil || pendingDrawnResize else { return }
        scheduledDrawnRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduledDrawnRefresh = false
            self.drainDrawnRefresh()
        }
    }

    private func drainDrawnRefresh() {
        guard !refreshingDrawnRows, model.mergingTransition == nil, !model.isLiveResizing else { return }
        guard !list.publishingDrawnRows else {
            scheduleDrawnRefresh()
            return
        }
        let width = model.frame.width
        let resized = pendingDrawnResize
        let measured = completedDrawnMeasurement.map { $0.points == width && $0.epoch == drawnWidth.epoch } == true
        guard width > 0, width == drawnWidth.points else { return }
        pendingDrawnResize = false
        completedDrawnMeasurement = nil
        guard measured || resized else { return }
        drawnWidth = .init(points: width, epoch: drawnWidth.epoch, isSettled: true)
        refreshingDrawnRows = true
        defer {
            refreshingDrawnRows = false
            scheduleDrawnRefresh()
        }
        syncRows(animated: false, measurement: true)
        model.presentClip()
        surfaceDidChange()
    }

    func selectionPresenceChanged() {
        syncRows(animated: false, selection: true)
        model.presentClip()
    }

    private func syncRows(animated: Bool = true, measurement: Bool = false, selection: Bool = false) {
        let items = model.list
        guard !items.isEmpty || !list.order.isEmpty else { return }
        let prepared = model.prepareEngineRepublish(cause: measurement ? .width : .history)
        Platform.current.compositor.begin(animated: nil)
        defer { Platform.current.compositor.commit() }
        publish(holding: prepared?.hold) {
            list.set(newestFirst: items, animated: animated && !list.order.isEmpty && prepared == nil, drawnWidth: drawnWidth, measurement: measurement, selection: selection)
        }
        if let prepared { model.finishEngineRepublish(prepared.decision) }
        scheduleDrawnRefresh()
        pins.update()
    }

    func republishMeasuredRows() {
        syncRows(animated: false)
    }

    var hasPendingDrawnResizeRefresh: Bool {
        pendingDrawnResize || scheduledDrawnRefresh || completedDrawnMeasurement != nil || model.hasPendingMeasurement
    }

    private var documentTopFromGeometry: CGFloat? {
        guard let rows = historyRows, rows.count > 0 else { return nil }
        return rows.contentTop(loomRow: rows.loomRow(newest: 0)) + model.rectOf(index: 0).maxY
    }

    func calibrateDocumentFrame() {
        guard mountedScrollDocument != nil, let top = documentTopFromGeometry else { return }
        let size = model.documentSize
        documentFrame = NSMakeRect(0, top - size.height, size.width, size.height)
    }

    var historyRows: ChatLoomHistoryRows? {
        guard model.mergingTransition == nil, list.order.count == model.count else { return nil }
        return list.historyRows
    }
}

extension ChatLoomHistoryListHost: ChatSelectTextSource {
    func selectionScroller(for event: PlatformInputEvent) -> LoomView? {
        let view = list.root
        guard !event.modifiers.contains(.control), let window = view.hostWindow, (event.hostWindow ?? window) === window,
              window.host(at: event.locationInWindow)?.isWithin(view) == true,
              let scroll = list.scrollElement else { return nil }
        let point = view.convert(event.locationInWindow, from: nil)
        let frame = view.rect(of: scroll)
        return ChatHistoryScrollerGesture.contains(point, frame: frame, contentHeight: scroll.contentSize.height,
                                                  showsIndicator: scroll.style.scrollIndicators) ? view : nil
    }

    var selectionCoordinates: ChatSelectionCoordinates? {
        if let document = surfaceDocumentCoordinates { return document }
        let container = model.container
        let height = max(model.documentSize.height, container.bounds.height)
        let frame = NSMakeRect(0, container.bounds.height + model.clipBounds.minY - height, container.bounds.width, height)
        return ChatSelectionCoordinates(container: container, documentFrame: frame)
    }

    var selectionRowCount: Int { model.count }
    func selectionRow(at documentPoint: NSPoint) -> Int { model.row(at: documentPoint) }
    func selectionRowFrame(stableId: AnyHashable) -> NSRect? { model.item(stableId: stableId).map { model.rectOf(item: $0) } }
    var selectionList: ChatLoomHistoryList? { list }
    func selectionItem(at row: Int) -> HostedRowItem? { model.optionalItem(at: row) }
    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool {
        guard let item = model.optionalItem(at: row) else { return false }
        return list.drawnCanMultiselect(item, location: location) ?? item.canMultiselectTextIn(location)
    }
    func selectionContains(windowPoint: NSPoint) -> Bool {
        guard let superview = model.container.superview else { return false }
        return NSPointInRect(superview.convert(windowPoint, from: nil), model.container.frame)
    }

    func selectionOwns(_ hitView: PlatformHost?, at windowPoint: CGPoint) -> Bool {
        guard let hitView else { return false }
        return sequence(first: hitView, next: \.parentHost).contains { $0 === model.container || pins.owns($0, at: windowPoint) }
    }

    func selectionMouseInside() -> Bool { model.container._mouseInside() }
    func selectionAddScrollListener(_ listener: @escaping () -> Void) -> AnyObject {
        let scrollListener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { _ in listener() })
        model.addScroll(listener: scrollListener)
        return scrollListener
    }
    func selectionRemoveScrollListener(_ token: AnyObject) {
        guard let listener = token as? TableScrollListener else { return }
        model.removeScroll(listener: listener)
    }
}

extension LoomRowMotion.Policy {
    static let chatHistory = LoomRowMotion.Policy(document: try? LoomScreenSource.bundled(id: "chat.history.row-motion", bundle: .module).bundledDocument())
}
