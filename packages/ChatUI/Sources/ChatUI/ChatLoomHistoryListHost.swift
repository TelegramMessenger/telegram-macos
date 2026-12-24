import Foundation
import HostedRows
import PlatformServices; import FoundationUtils
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import InputDataUI
import ChatHistoryPosition
import ChatDrawnRows
import TelegramTheme

final class ChatLoomHistoryListHost: ChatLoomHistorySurface {
    let list: ChatLoomHistoryList
    let model: ChatLoomHistoryModel
    private(set) lazy var headers = ChatHistoryHeaders(list: list)
    private(set) lazy var photos = ChatHistoryPhotos(list: list)
    private var pins: [ChatHistoryPins] { [photos, headers] }
    private var pendingDrawnResize = false
    private var drawnWidth: ChatLoomHistoryList.DrawnWidth
    private var completedDrawnMeasurement: ChatLoomHistoryList.DrawnWidth?
    private var refreshingDrawnRows = false
    private var scheduledDrawnRefresh = false
    private var scrollGeneration = 0
    private let motion = LoomRowMotion(policy: .chatHistory)
    private var quiet = 0
    private var documentFrame: NSRect = .zero
    private var lastViewportSize: NSSize
    private var appliedScrollObserver: Int?
    private let metricsDisposable = MetaDisposable()

    init?(model: ChatLoomHistoryModel, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, bubbleShape: ChatLoomBubbleShape, drawnOptions: ChatLoomDrawnRows.Options = .init(measures: true)) {
        let frame = model.viewportFrame
        guard let list = ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: bubbleShape, drawnOptions: drawnOptions),
              let viewport = list.loomView else { return nil }
        self.list = list
        self.model = model
        self.drawnWidth = .init(points: frame.width, epoch: 0, isSettled: true)
        self.lastViewportSize = frame.size
        viewport.autoresizingMask = []
        model.attachViewport(viewport)
        list.loomView?.addLiveScrollObserver { [weak self] _, started in
            self?.model.surfaceLiveScroll(started: started)
        }
        list.onScroll = { [weak self] in
            self?.didScroll()
        }
        list.republishMeasured = { [weak self] in
            guard let self else { return false }
            self.republishMeasuredRows()
            return true
        }
        appliedScrollObserver = list.loomView?.addScrollObserver { [weak self] _ in
            guard let self else { return }
            self.model.surfaceDidApplyScroll(withinRows: self.list.loomView?.scrollAppliedWithinListWindow == true)
        }
        model.surface = self
        headers.mount = { [weak self] view in
            guard let self else { return }
            self.model.addViewportAccessory(view, above: self.photos.screen?.view ?? self.list.view)
        }
        photos.mount = { [weak self] view in
            guard let self else { return }
            self.model.addViewportAccessory(view, above: self.list.view)
        }
        metricsDisposable.set((ChatHistoryMetrics.changes |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self else { return }
            self.model.reloadData()
            self.photos.metricsChanged()
        }))
    }

    deinit {
        metricsDisposable.dispose()
        list.interaction.native?.historyDetached()
        if let appliedScrollObserver { list.loomView?.removeScrollObserver(appliedScrollObserver) }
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

    func holdContent(_ transition: ContainedViewLayoutTransition, while resize: () -> Void) {
        let top = surfaceContentTop, height = list.view.frame.height
        resize()
        guard case let .animated(duration, curve) = transition, list.view.frame.height != height, let top, let next = surfaceContentTop else { return }
        list.view.slideViewport(by: top - next, duration: duration, timing: .curve(curve == .spring ? .easeOut : PlatformCurve(curve)))
    }

    private var mountedScrollDocument: PlatformHost? {
        guard let view = list.loomView, let scroll = list.scrollElement else { return nil }
        return view.mountedMediaDocument(for: scroll)
    }

    var surfaceDocumentCoordinates: ChatHistoryDocumentCoordinates? {
        mountedScrollDocument.map { ChatHistoryDocumentCoordinates(container: $0, documentFrame: documentFrame) }
    }

    var surfaceContentTop: CGFloat? {
        guard let scroll = list.scrollElement else { return nil }
        return scroll.contentLead + scroll.contentInsetTop - scroll.scrollOffset.y
    }

    var surfaceDistance: CGFloat? {
        guard let scroll = list.scrollElement else { return nil }
        return scroll.maxScrollOffset - scroll.scrollOffset.y
    }

    private var isMerging: Bool {
        model.mergingTransition != nil
    }

    private func didScroll() {
        guard quiet == 0 else { return }
        model.surfaceDidScroll()
    }

    func surfacePresent(_ items: [HostedRowItem], animated _: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        let held = hold.map { hold in
            LoomView.LoomScrollPosition(key: .int(list.key(for: hold.item)), offset: hold.rowTop)
        }
        Platform.current.compositor.begin(animated: nil)
        defer { Platform.current.compositor.commit() }
        quiet += 1
        if let held {
            list.loomView?.setScrollPosition(held, updateImmediately: false)
        }
        list.set(newestFirst: items, animated: false, drawnWidth: drawnWidth, inserted: inserted, morphing: morphing)
        #if DEBUG
        if ChatHistoryTrace.enabled, let held, let loomView = list.loomView, let scroll = list.scrollElement {
            ChatHistoryTrace.log("loom.present held=\(held.key)@\(held.offset) offset=\(scroll.scrollOffset.y) visual=\(loomView.visualScrollOffset(of: scroll).y) max=\(scroll.maxScrollOffset)")
        }
        #endif
        if held != nil {
            list.loomView?.setScrollPosition(nil)
        }
        quiet -= 1
        scheduleDrawnRefresh()
        calibrateDocumentFrame()
        pins.forEach { $0.update() }
    }

    func surfaceShow(distance: CGFloat) {
        guard let loomView = list.loomView, let scroll = list.scrollElement else { return }
        let target = min(max(0, scroll.maxScrollOffset - distance), scroll.maxScrollOffset)
        let moving = hasActiveScrollGlide
        guard moving || abs(target - scroll.scrollOffset.y) > 0.01 else { return }
        ChatHistoryTrace.log("loom.show target=\(target) from=\(scroll.scrollOffset.y) moving=\(moving)")
        quiet += 1
        if moving {
            scrollGeneration &+= 1
            loomView.scrollByUser(scroll, by: 0)
        }
        loomView.scroll(scroll, toOffset: target, animated: false)
        quiet -= 1
        surfaceDidChange()
    }

    func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: PlatformCurve, completion: @escaping (Bool) -> Void) {
        guard let loomView = list.loomView, let scroll = list.scrollElement else {
            completion(false)
            return
        }
        scrollGeneration &+= 1
        let generation = scrollGeneration
        if let start {
            let offset = min(max(0, scroll.maxScrollOffset - start), scroll.maxScrollOffset)
            quiet += 1
            loomView.scroll(scroll, toOffset: offset, animated: false)
            quiet -= 1
        }
        let target = min(max(0, scroll.maxScrollOffset - distance), scroll.maxScrollOffset)
        guard duration > 0, abs(target - scroll.scrollOffset.y) > 0.5 || hasActiveScrollGlide else {
            if hasActiveScrollGlide || abs(target - scroll.scrollOffset.y) > 0.01 {
                quiet += 1
                loomView.scroll(scroll, toOffset: target, animated: false)
                quiet -= 1
            }
            surfaceDidChange()
            completion(true)
            return
        }
        ChatHistoryTrace.log("loom.animate target=\(target) from=\(scroll.scrollOffset.y) duration=\(duration)")
        loomView.scroll(scroll, toOffset: target, animated: true, duration: duration, timing: .curve(timing)) { [weak self] landed in
            completion(self?.scrollGeneration == generation && landed)
        }
    }

    var hasActiveScrollGlide: Bool {
        guard let view = list.loomView, let scroll = list.scrollElement else { return false }
        return view.scrollFlight(of: scroll) != nil
    }

    func surfaceFreezeScroll() {
        guard hasActiveScrollGlide, let loomView = list.loomView, let scroll = list.scrollElement else { return }
        ChatHistoryTrace.log("loom.freeze at=\(loomView.visualScrollOffset(of: scroll).y) model=\(scroll.scrollOffset.y)")
        scrollGeneration &+= 1
        quiet += 1
        loomView.scrollByUser(scroll, by: 0)
        quiet -= 1
        surfaceDidChange()
    }

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {
        pins.forEach { $0.hold() }
        let list = self.list
        motion.begin(view: list.loomView, removing: removing, reshaping: reshaping, targets: { view, root in
            Self.rowMotionTargets(list: list, items: items, range: range, presented: true, view: view, root: root)
        })
    }

    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) {
        let list = self.list
        self.motion.end(motion, view: list.loomView, targets: { view, root in
            Self.rowMotionTargets(list: list, items: items, range: range, presented: false, view: view, root: root)
        })
        calibrateDocumentFrame()
        for pin in pins {
            pin.layout()
            pin.release(!motion.follows && (motion.slides || motion.resizes) ? .chatHistory : nil)
        }
    }

    private static func rowMotionTargets(list: ChatLoomHistoryList, items: [HostedRowItem], range: NSRange, presented: Bool, view: LoomView, root: LoomHostLayer) -> [AnyHashable: LoomRowMotion.Target] {
        guard let root = root.appKitLayer else { return [:] }
        let window = range.location ..< min(items.count, range.location + range.length)
        var result: [AnyHashable: LoomRowMotion.Target] = [:]
        for index in window {
            let item = items[index]
            guard let key = list.drawnKey(for: item), let element = list.realizedRowElement(key: key), !isLifted(element, in: view) else { continue }
            result[item.stableId] = LoomRowMotion.drawnTarget(of: element, view: view, root: root, presented: presented)
        }
        return result
    }

    private static func isLifted(_ element: Element, in view: LoomView) -> Bool {
        var current: Element? = element
        for _ in 0 ..< 6 {
            guard let candidate = current else { return false }
            if view.unprojectedFrame(of: candidate) != nil { return true }
            current = candidate.parent
        }
        return false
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
        var widthChanged = false
        var syncedRows = false
        var prepared: (hold: (item: HostedRowItem, rowTop: CGFloat)?, decision: Decision)?
        var heldPosition: LoomView.LoomScrollPosition?

        let applyLayout = {
            if self.drawnWidth.points != frame.width {
                widthChanged = true
                self.drawnWidth = .init(points: frame.width, epoch: self.drawnWidth.epoch + 1, isSettled: false)
                self.completedDrawnMeasurement = nil
                self.pendingDrawnResize = true
                let items = self.model.list
                if !items.isEmpty || !self.list.order.isEmpty {
                    syncedRows = true
                    prepared = self.model.prepareEngineRepublish(cause: .width)
                    heldPosition = prepared?.hold.map { LoomView.LoomScrollPosition(key: .int(self.list.key(for: $0.item)), offset: $0.rowTop) }
                    if let heldPosition {
                        self.list.loomView?.setScrollPosition(heldPosition, updateImmediately: false)
                    }
                    self.list.set(newestFirst: items, animated: false, drawnWidth: self.drawnWidth, measurement: false, selection: false, visibleRange: self.model.isLiveResizing ? self.model.visibleRows() : nil)
                }
            }
            if self.list.setInsets(top: insets.top, bottom: insets.bottom) {
                changed = true
            }
            if changed {
                self.list.loomView?.updateNow()
            }
        }

        if let loomView = list.loomView {
            let structural = loomView.structuralAnimation
            loomView.structuralAnimation = 0
            loomView.performPresentationUpdate(applyLayout)
            loomView.structuralAnimation = structural
        } else {
            applyLayout()
        }

        if heldPosition != nil {
            list.loomView?.setScrollPosition(nil)
        }
        if let prepared {
            model.finishEngineRepublish(prepared.decision)
        }
        if widthChanged {
            scheduleDrawnRefresh()
        }
        if syncedRows {
            pins.forEach { $0.update() }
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
        pins.forEach { $0.layout() }
    }

    var surfaceAppliesScrollUpdates: Bool { list.loomView?.isApplyingScroll == true }

    var surfaceLayoutGeneration: Int? { list.loomView?.renderPasses }

    func surfaceDidMeasure(width: CGFloat) {
        guard model.frame.width == width, drawnWidth.points == width else { return }
        completedDrawnMeasurement = .init(points: width, epoch: drawnWidth.epoch, isSettled: true)
        scheduleDrawnRefresh()
    }

    func surfaceIsRealized(_ item: HostedRowItem) -> Bool {
        guard let rows = list.loomView?.runtime.lazyForEaches.first, let lazy = rows.lazyRows,
              let index = list.orderIndex(of: item), index < lazy.count else { return false }
        return lazy[index] != nil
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
        guard !refreshingDrawnRows, !isMerging, !model.isLiveResizing else { return }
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
        let held = prepared?.hold.map { LoomView.LoomScrollPosition(key: .int(list.key(for: $0.item)), offset: $0.rowTop) }
        Platform.current.compositor.begin(animated: nil)
        defer { Platform.current.compositor.commit() }
        quiet += 1
        if let held {
            list.loomView?.setScrollPosition(held, updateImmediately: false)
        }
        list.set(newestFirst: items, animated: animated && !list.order.isEmpty && prepared == nil, drawnWidth: drawnWidth, measurement: measurement, selection: selection)
        if held != nil {
            list.loomView?.setScrollPosition(nil)
        }
        quiet -= 1
        if let prepared {
            model.finishEngineRepublish(prepared.decision)
        }
        scheduleDrawnRefresh()
        pins.forEach { $0.update() }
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

    func updateStickInset(_ inset: CGFloat, animated _: Bool) {
        headers.setLine(inset)
    }

    var historyRows: ChatLoomHistoryRows? {
        guard !isMerging, list.order.count == model.count else { return nil }
        return list.historyRows
    }
}

extension ChatLoomHistoryListHost: ChatSelectTextSource {
    func selectionScroller(for event: PlatformInputEvent) -> LoomView? {
        guard !event.modifiers.contains(.control),
              let view = list.loomView, let window = view.window, event.hostWindow === window,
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
    func selectionStableId(at row: Int) -> AnyHashable {
        guard let item = model.optionalItem(at: row) else { return AnyHashable(0) }
        return item.stableId
    }
    func selectionPrepare(for event: PlatformInputEvent) { list.prepareInteraction(for: event) }
    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool {
        guard let item = model.optionalItem(at: row) else { return false }
        return list.drawnCanMultiselect(item, location: location) ?? item.canMultiselectTextIn(location)
    }
    func selectionContains(windowPoint: NSPoint) -> Bool {
        guard let superview = model.container.superview else { return false }
        return NSPointInRect(superview.convert(windowPoint, from: nil), model.container.frame)
    }

    func selectionOwns(_ hitView: PlatformHost?) -> Bool {
        var view = hitView
        while let current = view {
            if current === model.container || model.isViewportAccessory(current) { return true }
            view = current.parentHost
        }
        return false
    }

    func selectionMouseInside() -> Bool { model.container._mouseInside() }
    func selectionAutoscroll(with event: PlatformInputEvent) {
        guard let loomView = list.loomView, let scroll = list.scrollElement else { return }
        loomView.autoscroll(scroll, with: event)
    }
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
