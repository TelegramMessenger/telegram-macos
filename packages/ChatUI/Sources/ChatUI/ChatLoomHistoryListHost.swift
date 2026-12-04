import Cocoa
import HostedRows
import TGUIKit
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import InputDataUI
import ChatHistoryPosition

final class ChatLoomHistoryListHost: ChatLoomHistorySurface {
    #if LOOM_BENCH
    static var usesDrawnHistoryInBenchmark = false
    #endif

    static var isEnabled: Bool { true }

    #if DEBUG || LOOM_BENCH
    final class DrawnLabOptions {
        let shape: ChatLoomBubbleShape
        let rows: ChatLoomDrawnRows.Options

        init(shape: ChatLoomBubbleShape, rows: ChatLoomDrawnRows.Options) {
            self.shape = shape
            self.rows = rows
        }
    }
    #endif

    #if DEBUG
    static let drawnLabs = NSMapTable<AnyObject, DrawnLabOptions>.weakToStrongObjects()
    static let drawnOffsetForced = NSHashTable<AnyObject>.weakObjects()
    #endif

    static func isEnabled(for interaction: AnyObject) -> Bool {
        true
    }

    #if DEBUG || LOOM_BENCH
    static func drawnLabOptions(for interaction: AnyObject) -> DrawnLabOptions? {
        #if DEBUG
        return drawnLabs.object(forKey: interaction)
        #else
        return nil
        #endif
    }

    static func textOffset(for interaction: AnyObject) -> CGFloat {
        #if DEBUG
        return drawnOffsetForced.contains(interaction) ? 1 : 0
        #else
        return 0
        #endif
    }
    #endif

    let list: ChatLoomHistoryList
    let model: ChatLoomHistoryModel
    let documentOverlay = ChatLoomHistoryDocumentOverlay()
    private var selectionDocument: ChatLoomHistoryDocumentOverlay?
    let stickyHeaders = ChatLoomHistoryStickyHeaders()
    private(set) lazy var floatingAvatars = ChatHistoryFloatingAvatars(host: self)
    private var pendingDrawnResize = false
    private var drawnWidth: ChatLoomHistoryList.DrawnWidth
    private var completedDrawnMeasurement: ChatLoomHistoryList.DrawnWidth?
    private var refreshingDrawnRows = false
    private var scheduledDrawnRefresh = false
    private var scrollGeneration = 0
    private let motion = ChatLoomHistoryRowMotion()
    private var quiet = 0
    private var overlayCalibration: CGFloat = 0
    private var appliedScrollObserver: Int?
    #if DEBUG
    private let metricsDisposable = MetaDisposable()
    #endif

    init?(model: ChatLoomHistoryModel, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, bubbleShape: ChatLoomBubbleShape? = nil, textOffset: CGFloat = 0, drawnOptions: ChatLoomDrawnRows.Options = .init(measures: true)) {
        let container = model.container
        guard let list = ChatLoomHistoryList(context: context, environment: environment, frame: container.bounds, bubbleShape: bubbleShape, textOffset: textOffset, drawnOptions: drawnOptions) else { return nil }
        self.list = list
        self.model = model
        self.drawnWidth = .init(points: container.frame.width, epoch: 0, isSettled: true)
        list.view.autoresizingMask = []
        list.view.frame = container.bounds
        container.addSubview(list.view, positioned: .below, relativeTo: nil)
        stickyHeaders.attach(above: list.view)
        list.loomView?.mediaScrollOverlay = documentOverlay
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
            guard let self, self.model.positionEngine != nil else { return false }
            self.republishMeasuredRows()
            return true
        }
        appliedScrollObserver = list.loomView?.addScrollObserver { [weak self] _ in
            guard let self else { return }
            self.model.surfaceDidApplyScroll(withinRows: self.list.loomView?.scrollAppliedWithinListWindow == true)
        }
        model.surface = self
        #if DEBUG
        metricsDisposable.set((ChatHistoryMetrics.changes |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self, self.list.drawnRows != nil else { return }
            let visible = self.model.visibleItems()
            self.model.reloadData()
            self.model.saveScrollState(visible)
        }))
        #endif
    }

    deinit {
        #if DEBUG
        metricsDisposable.dispose()
        #endif
        list.interaction?.native?.historyDetached()
        if let appliedScrollObserver { list.loomView?.removeScrollObserver(appliedScrollObserver) }
        stickyHeaders.removeAll()
        stickyFloatingDidChange()
        if model.surface === self {
            model.surface = nil
        }
        stickyHeaders.container.removeFromSuperview()
        selectionDocument?.removeFromSuperview()
        list.view.removeFromSuperview()
    }

    var surfaceView: NSView { list.view }

    func slideContent(by offset: CGFloat, duration: Double, curve: ContainedViewLayoutTransitionCurve) {
        Self.slide(list.view, by: offset, duration: duration, curve: curve)
        Self.slide(stickyHeaders.container, by: offset, duration: duration, curve: curve)
    }

    static func slide(_ view: NSView, by offset: CGFloat, duration: Double, curve: ContainedViewLayoutTransitionCurve) {
        guard offset != 0, let layer = view.layer else { return }
        let direction: CGFloat = view.superview?.isFlipped == false ? -1 : 1
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = direction * offset
        animation.toValue = 0
        animation.isAdditive = true
        animation.duration = duration
        let name = curve.timingFunction
        animation.timingFunction = CAMediaTimingFunction(name: name == .spring ? .easeOut : name)
        layer.add(animation, forKey: nil)
    }

    var surfaceDocument: NSView? {
        documentOverlay.superview != nil ? documentOverlay : nil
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

    func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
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
        #if DEBUG || LOOM_BENCH
        if ChatHistoryTrace.enabled, let held, let loomView = list.loomView, let scroll = list.scrollElement {
            ChatHistoryTrace.log("loom.present held=\(held.key)@\(held.offset) offset=\(scroll.scrollOffset.y) visual=\(loomView.visualScrollOffset(of: scroll).y) max=\(scroll.maxScrollOffset)")
        }
        #endif
        if held != nil {
            list.loomView?.setScrollPosition(nil)
        }
        quiet -= 1
        scheduleDrawnRefresh()
        placeDocumentOverlay()
        floatingAvatars.itemsDidChange()
    }

    func surfaceShow(distance: CGFloat) {
        guard let loomView = list.loomView, let scroll = list.scrollElement else { return }
        let target = min(max(0, scroll.maxScrollOffset - distance), scroll.maxScrollOffset)
        let moving = CACurrentMediaTime() < glideEnds
        guard moving || abs(target - scroll.scrollOffset.y) > 0.01 else { return }
        ChatHistoryTrace.log("loom.show target=\(target) from=\(scroll.scrollOffset.y) moving=\(moving)")
        quiet += 1
        if moving {
            glideEnds = 0
            scrollGeneration &+= 1
            loomView.scrollByUser(scroll, by: 0)
        }
        loomView.scroll(scroll, toOffset: target, animated: false)
        quiet -= 1
        placeDocumentOverlay()
        layoutStickyHeaders()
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
            loomView.scroll(scroll, toOffset: offset, animated: false)
        }
        let target = min(max(0, scroll.maxScrollOffset - distance), scroll.maxScrollOffset)
        let function = timing == .spring ? CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0) : CAMediaTimingFunction(name: timing)
        guard duration > 0, abs(target - scroll.scrollOffset.y) > 0.5 else {
            if abs(target - scroll.scrollOffset.y) > 0.01 {
                loomView.scroll(scroll, toOffset: target, animated: false)
            }
            let visual = loomView.visualScrollOffset(of: scroll).y
            if duration > 0, abs(visual - scroll.scrollOffset.y) > 0.5 {
                floatingAvatars.scrolled(to: scroll.scrollOffset.y, from: visual, duration: duration, timing: function)
            } else {
                floatingAvatars.didScroll()
            }
            completion(true)
            return
        }
        let from = scroll.scrollOffset.y
        ChatHistoryTrace.log("loom.animate target=\(target) from=\(from) duration=\(duration)")
        glideEnds = CACurrentMediaTime() + duration
        defer { floatingAvatars.scrolled(to: target, from: from, duration: duration, timing: function) }
        loomView.scroll(scroll, toOffset: target, animated: true, duration: duration, timingFunction: function, completion: { [weak self] _ in
            guard let self else {
                completion(false)
                return
            }
            let landed = self.scrollGeneration == generation && abs((self.list.scrollElement?.scrollOffset.y ?? target) - target) <= 0.5
            completion(landed)
        })
    }

    private var glideEnds: CFTimeInterval = 0

    #if DEBUG || LOOM_BENCH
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
            let layers = element.map { ChatLoomHistoryRowMotion.renderLayers(in: $0) } ?? []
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
        guard CACurrentMediaTime() < glideEnds, let loomView = list.loomView, let scroll = list.scrollElement else { return }
        glideEnds = 0
        ChatHistoryTrace.log("loom.freeze at=\(loomView.visualScrollOffset(of: scroll).y) model=\(scroll.scrollOffset.y)")
        scrollGeneration &+= 1
        quiet += 1
        loomView.scrollByUser(scroll, by: 0)
        quiet -= 1
        floatingAvatars.didScroll()
    }

    func surfaceStopAnimation() {
        scrollGeneration &+= 1
        guard let loomView = list.loomView, let scroll = list.scrollElement else { return }
        loomView.scroll(scroll, toOffset: scroll.scrollOffset.y, animated: false)
        floatingAvatars.didScroll()
    }

    var rowMotionActive: Bool { motion.isActive }

    #if LOOM_BENCH
    static var benchmarkSkipsAvatarCapture = false
    #endif

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>) {
        #if LOOM_BENCH
        if !Self.benchmarkSkipsAvatarCapture {
            floatingAvatars.beginMotion()
        }
        #else
        floatingAvatars.beginMotion()
        #endif
        motion.begin(list: list, items: items, range: range, removing: removing)
    }

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {
        motion.begin(list: list, items: items, range: range, removing: removing, reshaping: reshaping)
    }

    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) {
        self.motion.end(motion, list: list, items: items, range: range)
        placeDocumentOverlay()
        layoutStickyHeaders(followsRows: motion.slides || motion.resizes)
        floatingAvatars.endMotion(motion)
    }

    func surfaceLayout(frame: NSRect, insets: NSEdgeInsets) {
        quiet += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
            quiet -= 1
        }
        let bounds = NSRect(origin: .zero, size: frame.size)
        if list.drawnRows != nil && drawnWidth.points != frame.width {
            drawnWidth = .init(points: frame.width, epoch: drawnWidth.epoch + 1, isSettled: false)
            completedDrawnMeasurement = nil
            pendingDrawnResize = true
            syncRows(animated: false)
            scheduleDrawnRefresh()
        }
        var changed = false
        if list.view.frame != bounds {
            list.view.frame = bounds
            changed = true
        }
        if stickyHeaders.container.frame != bounds {
            stickyHeaders.container.frame = bounds
            stickyHeaders.updateWidth(bounds.width)
        }
        if list.setInsets(top: insets.top, bottom: insets.bottom) {
            changed = true
        }
        guard changed else { return }
        list.loomView?.updateNow()
        placeDocumentOverlay()
        layoutStickyHeaders()
        floatingAvatars.invalidate(animated: false)
    }

    func surfaceRowView(for item: HostedRowItem, interactive: Bool) -> HostedRowView? {
        interactive ? list.interactiveRowView(for: item) : list.rowView(for: item)
    }

    func surfaceReload(_ item: HostedRowItem) {
        list.reload(item)
    }

    func surfaceReload(items: [HostedRowItem]) {
        guard list.drawnRows != nil else {
            for item in items {
                list.reload(item)
            }
            return
        }
        var keys = Set<Int>()
        for item in items {
            if list.rowView(for: item) != nil {
                list.reload(item)
            } else if let key = list.drawnKey(for: item) {
                keys.insert(key)
            }
        }
        if !keys.isEmpty {
            list.republishDrawn(keys: keys)
        }
    }

    func surfaceDidChange() {
        placeDocumentOverlay()
        layoutStickyHeaders()
    }

    var surfaceAppliesScrollUpdates: Bool { list.loomView?.isApplyingScroll == true }

    var surfaceLayoutGeneration: Int? { list.loomView?.renderPasses }

    var surfaceHasRowViews: Bool { list.hasRowViews }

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

    func surfaceFocus(_ item: HostedRowItem) {
        list.promote(item, reason: .focus)
    }

    func surfaceScrollWheel(_ event: NSEvent) {
        guard let loomView = list.loomView, let scroll = list.scrollElement else { return }
        loomView.scrollWheel(with: event, scrolling: scroll)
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
        playFocus(item: item, innerId: innerId, text: text, range: range)
    }

    @discardableResult
    func playFocus(item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool {
        if list.interaction?.native != nil, list.rowView(for: item) == nil {
            return list.focusAnimation(item, text: text, range: range)
        }
        guard let view = list.interactiveRowView(for: item) else { return false }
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
        placeDocumentOverlay()
        layoutStickyHeaders()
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

    var scheduledDrawnMeasurementWidth: CGFloat? {
        scheduledDrawnRefresh ? completedDrawnMeasurement?.points : nil
    }

    private var overlayTopFromGeometry: CGFloat? {
        guard let rows = historyRows, rows.count > 0 else { return nil }
        return rows.contentTop(loomRow: rows.loomRow(newest: 0)) + model.rectOf(index: 0).maxY
    }

    func placeDocumentOverlay() {
        guard let document = documentOverlay.superview else { return }
        var top: CGFloat?
        for view in document.subviews where view !== documentOverlay && !view.isHidden {
            guard let row = view as? HostedRowView, let item = row.item, let index = model.index(of: item), model.item(at: index) === item else { continue }
            top = row.frame.minY + model.rectOf(index: index).maxY
            break
        }
        let geometric = overlayTopFromGeometry
        if let top, let geometric {
            overlayCalibration = top - geometric
        }
        guard let top = top ?? geometric.map({ $0 + overlayCalibration }) else { return }
        let size = model.documentSize
        let frame = NSMakeRect(0, top - size.height, size.width, size.height)
        if documentOverlay.frame != frame {
            documentOverlay.frame = frame
        }
    }

    func setStickClasses(primary: AnyClass?, secondary: AnyClass?) {
        stickyHeaders.setClasses(primary: primary, secondary: secondary)
        layoutStickyHeaders()
        stickyFloatingDidChange()
    }

    func stickyFloatingDidChange() {
        stickyHeaders.syncInListRows(list)
    }

    func updateStickInset(_ inset: CGFloat, animated: Bool) {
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
        stickyHeaders.layout(items: model.list, geometry: historyRows, list: list, followsRows: followsRows)
    }

    var historyRows: ChatLoomHistoryRows? {
        guard !isMerging, list.order.count == model.count else { return nil }
        return list.historyRows
    }

    #if DEBUG
    static var trace: ((String) -> Void)?

    var geometry: String {
        guard let scroll = list.scrollElement else { return "no list" }
        return "loom frame \(list.view.frame) content \(scroll.contentSize.height) offset \(scroll.scrollOffset.y) max \(scroll.maxScrollOffset) insets \(scroll.contentInsetTop)/\(scroll.contentInsetBottom) lead \(scroll.contentLead) rows \(list.order.count); model frame \(model.frame) document \(model.documentSize.height) clip \(model.clipBounds) insets \(model.contentInsets.top)/\(model.contentInsets.bottom) count \(model.count)"
    }
    #endif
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

    var selectionItems: [HostedRowItem] { model.list }
    var selectionDocumentView: NSView? {
        if let document = model.documentContainer {
            return document
        }
        let selectionDocument = self.selectionDocument ?? ChatLoomHistoryDocumentOverlay()
        self.selectionDocument = selectionDocument
        let container = model.container
        if selectionDocument.superview !== container {
            selectionDocument.isHidden = true
            container.addSubview(selectionDocument, positioned: .below, relativeTo: nil)
        }
        let height = max(model.documentSize.height, container.bounds.height)
        let frame = NSMakeRect(0, container.bounds.height + model.clipBounds.minY - height, container.bounds.width, height)
        if selectionDocument.frame != frame {
            selectionDocument.frame = frame
        }
        return selectionDocument
    }
    var selectionRowCount: Int { model.count }
    func selectionRow(at documentPoint: NSPoint) -> Int { model.row(at: documentPoint) }
    func selectionStableId(at row: Int) -> AnyHashable {
        guard let item = model.optionalItem(at: row) else { return AnyHashable(0) }
        return item.stableId
    }
    func selectionRowView(at row: Int) -> HostedRowView? {
        guard let item = model.optionalItem(at: row) else { return nil }
        return list.interactiveRowView(for: item)
    }
    func selectionPrepare(for event: NSEvent) { list.prepareInteraction(for: event) }
    func selectionPrepareRows(_ rows: ClosedRange<Int>) { list.promoteDrawnRows(newestFirst: rows, reason: .pointer) }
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
            if current === model.container { return true }
            view = current.superview
        }
        return false
    }

    func selectionMouseInside() -> Bool { model.container._mouseInside() }
    func selectionEnumerateVisibleViews(_ callback: (HostedRowView) -> Void) { model.enumerateVisibleViews(with: callback) }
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

final class ChatLoomHistoryDocumentOverlay: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }

    override func isAccessibilityElement() -> Bool { false }
}
