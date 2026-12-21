import Cocoa
import HostedRows
import LoomAppKit; import FoundationUtils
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
    let stickyHeaders = ChatLoomHistoryStickyHeaders()
    private(set) lazy var floatingAvatars = ChatHistoryFloatingAvatars(host: self)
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
    private var documentCalibration: CGFloat = 0
    private var appliedScrollObserver: Int?
    private let metricsDisposable = MetaDisposable()

    init?(model: ChatLoomHistoryModel, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, bubbleShape: ChatLoomBubbleShape? = nil, drawnOptions: ChatLoomDrawnRows.Options = .init(measures: true)) {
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
        list.loomView?.onGlidePath = { [weak self] _ in
            self?.glidePathChanged()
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
        metricsDisposable.set((ChatHistoryMetrics.changes |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self, self.list.drawnRows != nil else { return }
            self.model.reloadData()
        }))
    }

    deinit {
        metricsDisposable.dispose()
        list.interaction?.native?.historyDetached()
        if let appliedScrollObserver { list.loomView?.removeScrollObserver(appliedScrollObserver) }
        stickyHeaders.removeAll()
        stickyFloatingDidChange()
        if model.surface === self {
            model.surface = nil
        }
        list.view.removeFromSuperview()
    }

    var surfaceView: NSView { list.view }

    func slideContent(by offset: CGFloat, duration: Double, curve: CAMediaTimingFunctionName) {
        list.loomView?.slideViewport(by: offset, duration: duration, timing: CAMediaTimingFunction(name: curve == .spring ? .easeOut : curve))
    }

    private var mountedScrollDocument: NSView? {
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
        floatingAvatars.didScroll()
    }

    func surfacePresent(_ items: [HostedRowItem], animated _: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        stickyHeaders.invalidateRows()
        let held = hold.map { hold in
            LoomView.LoomScrollPosition(key: .int(list.key(for: hold.item)), offset: hold.rowTop)
        }
        CATransaction.begin()
        defer { CATransaction.commit() }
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
        floatingAvatars.itemsDidChange()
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
        floatingAvatars.didScroll()
    }

    func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void) {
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
        let function = timing == .spring ? LoomView.scrollTimingFunction : CAMediaTimingFunction(name: timing)
        guard duration > 0, abs(target - scroll.scrollOffset.y) > 0.5 || hasActiveScrollGlide else {
            if hasActiveScrollGlide || abs(target - scroll.scrollOffset.y) > 0.01 {
                quiet += 1
                loomView.scroll(scroll, toOffset: target, animated: false)
                quiet -= 1
            }
            surfaceDidChange()
            let visual = loomView.visualScrollOffset(of: scroll).y
            if duration > 0, abs(visual - scroll.scrollOffset.y) > 0.5 {
                floatingAvatars.scrolled(from: visual, duration: duration, timing: function)
            } else {
                floatingAvatars.didScroll()
            }
            completion(true)
            return
        }
        ChatHistoryTrace.log("loom.animate target=\(target) from=\(scroll.scrollOffset.y) duration=\(duration)")
        loomView.scroll(scroll, toOffset: target, animated: true, duration: duration, timingFunction: function) { [weak self] landed in
            completion(self?.scrollGeneration == generation && landed)
        }
        if let flight = loomView.scrollFlight(of: scroll) {
            floatingAvatars.scrolled(from: flight.from, duration: flight.remaining, timing: function)
        } else {
            floatingAvatars.didScroll()
        }
    }

    var hasActiveScrollGlide: Bool {
        guard let view = list.loomView, let scroll = list.scrollElement else { return false }
        return view.scrollFlight(of: scroll) != nil
    }

    #if DEBUG
    private var rowTraceTimer: Foundation.Timer?

    func traceRow(_ item: HostedRowItem, seconds: Double) {
        guard ChatHistoryTrace.enabled else { return }
        rowTraceTimer?.invalidate()
        let stableId = item.stableId
        let start = CACurrentMediaTime()
        let timer = Foundation.Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            let elapsed = CACurrentMediaTime() - start
            if elapsed > seconds {
                timer.invalidate()
                self.rowTraceTimer = nil
                return
            }
            guard let current = self.model.item(stableId: stableId) else {
                ChatHistoryTrace.log("row.frame gone")
                return
            }
            let element = self.list.drawnKey(for: current).flatMap { self.list.realizedRowElement(key: $0) }
            let frame = element.flatMap { element in self.list.loomView.map { $0.rect(of: element) } }
            let layers = element.map { LoomRowMotion.renderLayers(in: $0) } ?? []
            var visible = 0
            var filled = 0
            var keys: [String] = []
            var top = CGFloat.greatestFiniteMagnitude
            let rootPresented = self.list.loomView?.layer?.presentation()
            for layer in layers {
                let presented = layer.presentation() ?? layer
                if presented.opacity > 0.01, !presented.isHidden { visible += 1 }
                if layer.contents != nil { filled += 1 }
                keys.append("\(type(of: layer)):\((layer.animationKeys() ?? []).joined(separator: "+"))@\(Int(layer.position.y))")
                var parent = layer.superlayer
                var depth = 0
                while let current = parent, depth < 3 {
                    if let animationKeys = current.animationKeys(), !animationKeys.isEmpty {
                        keys.append("^\(type(of: current)):\(animationKeys.joined(separator: "+"))")
                    }
                    parent = current.superlayer
                    depth += 1
                }
                if let rootPresented {
                    top = min(top, presented.convert(presented.bounds, to: rootPresented).minY)
                }
            }
            ChatHistoryTrace.log(String(format: "row.frame dt=%.3f top=%.1f layers=%d visible=%d filled=%d layerTop=%.1f ", elapsed, frame?.minY ?? -1, layers.count, visible, filled, top == .greatestFiniteMagnitude ? -1 : top) + self.traceScrollState + " " + keys.joined(separator: ","))
        }
        rowTraceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private var traceScrollState: String {
        guard let view = list.loomView, let scroll = list.scrollElement else { return "-" }
        return String(format: "model=%.1f visual=%.1f", scroll.scrollOffset.y, view.visualScrollOffset(of: scroll).y)
    }
    #endif

    func surfaceFreezeScroll() {
        guard hasActiveScrollGlide, let loomView = list.loomView, let scroll = list.scrollElement else { return }
        ChatHistoryTrace.log("loom.freeze at=\(loomView.visualScrollOffset(of: scroll).y) model=\(scroll.scrollOffset.y)")
        scrollGeneration &+= 1
        quiet += 1
        loomView.scrollByUser(scroll, by: 0)
        quiet -= 1
        surfaceDidChange()
        floatingAvatars.didScroll()
    }

    var rowMotionActive: Bool { motion.isActive }

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {
        floatingAvatars.beginMotion()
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
        layoutStickyHeaders(followsRows: motion.slides || motion.resizes)
        floatingAvatars.endMotion(motion)
    }

    private static func rowMotionTargets(list: ChatLoomHistoryList, items: [HostedRowItem], range: NSRange, presented: Bool, view: LoomView, root: CALayer) -> [AnyHashable: LoomRowMotion.Target] {
        let window = range.location ..< min(items.count, range.location + range.length)
        var result: [AnyHashable: LoomRowMotion.Target] = [:]
        for index in window {
            let item = items[index]
            guard let key = list.drawnKey(for: item), let element = list.realizedRowElement(key: key), !isLifted(element, in: view) else { continue }
            if let hosted = list.rowView(for: item), hosted.item === item, let target = LoomRowMotion.hostedTarget(hosted.view, root: root, presented: presented) {
                result[item.stableId] = target
            } else {
                result[item.stableId] = LoomRowMotion.drawnTarget(of: element, view: view, root: root, presented: presented)
            }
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

    func surfaceLayout(frame: NSRect, insets: NSEdgeInsets) {
        quiet += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
            quiet -= 1
        }
        var changed = lastViewportSize != frame.size
        lastViewportSize = frame.size
        var widthChanged = false
        var syncedRows = false
        var prepared: (hold: (item: HostedRowItem, rowTop: CGFloat)?, decision: Decision)?
        var heldPosition: LoomView.LoomScrollPosition?

        let applyLayout = {
            if self.list.drawnRows != nil && self.drawnWidth.points != frame.width {
                widthChanged = true
                self.drawnWidth = .init(points: frame.width, epoch: self.drawnWidth.epoch + 1, isSettled: false)
                self.completedDrawnMeasurement = nil
                self.pendingDrawnResize = true
                self.stickyHeaders.invalidateRows()
                let items = self.model.list
                if !items.isEmpty || !self.list.order.isEmpty {
                    syncedRows = true
                    prepared = self.model.prepareEngineRepublish(cause: .history)
                    heldPosition = prepared?.hold.map { LoomView.LoomScrollPosition(key: .int(self.list.key(for: $0.item)), offset: $0.rowTop) }
                    if let heldPosition {
                        self.list.loomView?.setScrollPosition(heldPosition, updateImmediately: false)
                    }
                    self.list.set(newestFirst: items, animated: false, drawnWidth: self.drawnWidth, measurement: false, selection: false)
                }
            }
            if changed {
                self.stickyHeaders.updateWidth(frame.width)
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
            floatingAvatars.itemsDidChange()
        }
        guard changed else { return }
        surfaceDidChange()
        if !syncedRows {
            floatingAvatars.invalidate(animated: false)
        }
    }

    func surfaceRowView(for item: HostedRowItem) -> HostedRowView? {
        list.rowView(for: item)
    }

    func surfaceReload(_ item: HostedRowItem) {
        list.reload(item)
    }

    func surfaceReload(items: [HostedRowItem]) {
        list.reload(items: items)
    }

    func surfaceDidChange() {
        calibrateDocumentFrame()
        layoutStickyHeaders()
    }

    var surfaceAppliesScrollUpdates: Bool { list.loomView?.isApplyingScroll == true }

    var surfaceLayoutGeneration: Int? { list.loomView?.renderPasses }

    func surfaceDidScrollWithinRows() {
        guard stickyHeaders.isActive, !isMerging else { return }
        if let scroll = list.scrollElement,
           stickyHeaders.scrolledWithinLayout(scrollOffset: scroll.scrollOffset.y, maxScrollOffset: scroll.maxScrollOffset, count: model.list.count) {
            return
        }
        layoutStickyHeaders()
    }

    func surfaceDidMeasure(width: CGFloat) {
        guard list.drawnRows != nil, model.frame.width == width, drawnWidth.points == width else { return }
        completedDrawnMeasurement = .init(points: width, epoch: drawnWidth.epoch, isSettled: true)
        scheduleDrawnRefresh()
    }

    func surfaceIsRealized(_ item: HostedRowItem) -> Bool {
        if list.rowView(for: item) != nil {
            return true
        }
        guard let rows = list.loomView?.runtime.lazyForEaches.first, let lazy = rows.lazyRows,
              let index = list.orderIndex(of: item), index < lazy.count else { return false }
        return lazy[index] != nil
    }

    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool {
        if item is ChatHistoryContentFallbackItem, list.rowView(for: item) == nil {
            return list.focusAnimation(item, innerId: innerId, text: text, range: range)
        }
        guard let view = list.rowView(for: item) else {
            return list.focusAnimation(item, innerId: innerId, text: text, range: range)
        }
        view.focusAnimation(innerId, text: text, range: range)
        return true
    }

    private func scheduleDrawnRefresh() {
        guard !scheduledDrawnRefresh, !refreshingDrawnRows,
              completedDrawnMeasurement != nil || pendingDrawnResize else { return }
        scheduledDrawnRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduledDrawnRefresh = false
            self.drainDrawnRefresh()
        }
    }

    private func drainDrawnRefresh() {
        guard !refreshingDrawnRows, !isMerging else { return }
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
        guard list.drawnRows != nil else { return }
        syncRows(animated: false, selection: true)
        model.presentClip()
    }

    private func syncRows(animated: Bool = true, measurement: Bool = false, selection: Bool = false) {
        stickyHeaders.invalidateRows()
        let items = model.list
        guard !items.isEmpty || !list.order.isEmpty else { return }
        let prepared = model.prepareEngineRepublish(cause: measurement ? .width : .history)
        let held = prepared?.hold.map { LoomView.LoomScrollPosition(key: .int(list.key(for: $0.item)), offset: $0.rowTop) }
        CATransaction.begin()
        defer { CATransaction.commit() }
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
        floatingAvatars.itemsDidChange()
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
        guard let document = mountedScrollDocument else { return }
        var top: CGFloat?
        let rows = Dictionary(list.visibleRowViews.map { (ObjectIdentifier($0.view), $0) }, uniquingKeysWith: { first, _ in first })
        for view in document.subviews where !view.isHidden {
            guard let row = rows[ObjectIdentifier(view)], let item = row.item, let index = model.index(of: item), model.item(at: index) === item else { continue }
            top = view.frame.minY + model.rectOf(index: index).maxY
            break
        }
        let geometric = documentTopFromGeometry
        if let top, let geometric {
            documentCalibration = top - geometric
        }
        guard let top = top ?? geometric.map({ $0 + documentCalibration }) else { return }
        let size = model.documentSize
        documentFrame = NSMakeRect(0, top - size.height, size.width, size.height)
    }

    func setStickClasses(primary: AnyClass?, secondary: AnyClass?) {
        stickyHeaders.setClasses(primary: primary, secondary: secondary)
        layoutStickyHeaders()
        stickyFloatingDidChange()
    }

    func stickyFloatingDidChange() {
        stickyHeaders.syncInListRows(list)
    }

    func updateStickInset(_ inset: CGFloat, animated _: Bool) {
        guard stickyHeaders.setInset(inset) else { return }
        layoutStickyHeaders()
    }

    private func glidePathChanged() {
        floatingAvatars.glideChanged()
        guard stickyHeaders.isActive else { return }
        if list.loomView?.isUpdating == true {
            DispatchQueue.main.async { [weak self] in self?.layoutStickyHeaders() }
        } else {
            layoutStickyHeaders()
        }
    }

    private func layoutStickyHeaders(followsRows: Bool = false) {
        guard stickyHeaders.isActive, !isMerging else { return }
        stickyHeaders.layout(items: model.list, geometry: historyRows, list: list, followsRows: followsRows) { [model] view, anchor in
            model.addViewportAccessory(view, above: anchor)
        }
    }

    var historyRows: ChatLoomHistoryRows? {
        guard !isMerging, list.order.count == model.count else { return nil }
        return list.historyRows
    }
}

extension ChatLoomHistoryListHost: ChatSelectTextSource {
    func selectionScroller(for event: NSEvent) -> LoomView? {
        guard !event.modifierFlags.contains(.control),
              let view = list.loomView, let window = view.window, event.window === window,
              let hit = window.contentView?.hitTest(event.locationInWindow), hit === view || hit.isDescendant(of: view),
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
    func selectionRowView(at row: Int) -> HostedRowView? {
        guard let item = model.optionalItem(at: row) else { return nil }
        return list.rowView(for: item)
    }
    func selectionPrepare(for event: NSEvent) { list.prepareInteraction(for: event) }
    func selectionCanMultiselect(at row: Int, location: NSPoint) -> Bool {
        guard let item = model.optionalItem(at: row) else { return false }
        return list.drawnCanMultiselect(item, location: location) ?? item.canMultiselectTextIn(location)
    }
    func selectionContains(windowPoint: NSPoint) -> Bool {
        guard let superview = model.container.superview else { return false }
        return NSPointInRect(superview.convert(windowPoint, from: nil), model.container.frame)
    }

    func selectionOwns(_ hitView: NSView?) -> Bool {
        var view = hitView
        while let current = view {
            if current === model.container || model.isViewportAccessory(current) { return true }
            view = current.superview
        }
        return false
    }

    func selectionMouseInside() -> Bool { model.container._mouseInside() }
    func selectionAutoscroll(with event: NSEvent) {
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
