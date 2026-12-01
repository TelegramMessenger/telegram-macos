import Cocoa
import TGUIKit
import TelegramTheme
import SwiftSignalKit
import Localization

public final class HTMLBubbleView: View, HTMLBubbleVisibility, HorizontalScrollConsuming {
    public static let scrollIndicatorInset: CGFloat = 8

    public private(set) var state: HTMLBubbleState?
    private var bubbleAppearance: HTMLBubbleAppearance?
    private var maxWidth: CGFloat = 0
    private var observer: Int?
    private var tileLayers: [CALayer] = []
    private var currentKey: String?
    private let renderQueue = DispatchQueue(label: "org.telegram.HTMLBubbleView", qos: .userInitiated, target: HTMLBubbleRenderer.queue)
    private var rendering = false
    private var renderAgain = false
    private let contentLayer = CALayer()
    private let tilesLayer = CALayer()
    private var currentTiles: [HTMLBubbleTile] = []
    private var currentRendering: HTMLBubbleRendering?
    private var twidgetView: NSView?
    private let twidgetSnapshotLayer = CALayer()
    private var shownTwidgetSnapshot: HTMLTwidgetSnapshot?
    private lazy var twidgetContainer: HTMLTwidgetContainer = {
        let view = HTMLTwidgetContainer(frame: .zero)
        view.wantsLayer = true
        return view
    }()
    private var currentSize: CGSize = .zero
    private var activeTransition: HTMLBubbleTransition?
    private let indicatorLayer = CALayer()
    private var contentExtent: CGFloat = 0
    private var scrollX: CGFloat = 0
    private var appliedVersion: Int = -1
    private let statsOverlay = HTMLBubbleStatsOverlay()
    private var statsTimer: SwiftSignalKit.Timer?

    public var onContentChanged: ((_ size: NSSize, _ animated: Bool) -> Void)?

    struct PendingTransition {
        let kind: String
        let top: CGFloat
        let unchangedBottom: CGFloat
        let pinned: Bool
    }

    static let resizeDuration: CFTimeInterval = 0.2

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.isOpaque = false
        layer?.masksToBounds = true
        contentLayer.addSublayer(tilesLayer)
        layer?.addSublayer(contentLayer)
        indicatorLayer.cornerRadius = 1.5
        indicatorLayer.isHidden = true
        layer?.addSublayer(indicatorLayer)
        layer?.addSublayer(statsOverlay.layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        statsTimer?.invalidate()
        detach()
    }

    public var crossfadesNextState = false
    private let crossfadeLayer = CALayer()
    private var crossfadeToken = 0

    private func beginCrossfade(from snapshot: HTMLTwidgetSnapshot) {
        crossfadeToken += 1
        let token = crossfadeToken
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        crossfadeLayer.removeAllAnimations()
        crossfadeLayer.anchorPoint = .zero
        crossfadeLayer.frame = contentBounds
        crossfadeLayer.zPosition = 5
        crossfadeLayer.opacity = 1
        snapshot.install(in: crossfadeLayer)
        if crossfadeLayer.superlayer == nil {
            layer?.addSublayer(crossfadeLayer)
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.crossfadeToken == token {
                self?.endCrossfade()
            }
        }
    }

    private func endCrossfadeIfReady() {
        if crossfadeLayer.superlayer != nil, state?.twidgetReady == true {
            endCrossfade()
        }
    }

    private func endCrossfade() {
        guard crossfadeLayer.superlayer != nil else {
            return
        }
        crossfadeToken += 1
        let token = crossfadeToken
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = crossfadeLayer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self = self, self.crossfadeToken == token else {
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.crossfadeLayer.removeAllAnimations()
            self.crossfadeLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
            self.crossfadeLayer.removeFromSuperlayer()
            CATransaction.commit()
        }
        crossfadeLayer.removeAllAnimations()
        crossfadeLayer.opacity = 0
        crossfadeLayer.add(fade, forKey: "crossfade")
        CATransaction.commit()
    }

    public func update(state: HTMLBubbleState, appearance: HTMLBubbleAppearance, maxWidth: CGFloat, rendering: HTMLBubbleRendering?) {
        let crossfade = crossfadesNextState
        crossfadesNextState = false
        if self.state !== state {
            if crossfade, window != nil, let snapshot = self.state?.captureTwidgetSnapshot() {
                beginCrossfade(from: snapshot)
            }
            if let previous = self.state {
                NotificationCenter.default.removeObserver(self, name: HTMLBubbleView.twidgetReleased, object: previous)
            }
            detach()
            self.state = state
            if !state.engine.usesWidgetSandbox {
                state.visibility = self
            } else if window != nil {
                NotificationCenter.default.addObserver(self, selector: #selector(twidgetReleasedNotification(_:)), name: HTMLBubbleView.twidgetReleased, object: state)
            }
            observer = state.addObserver { [weak self] in
                self?.contentDidChange()
            }
            currentKey = nil
            appliedVersion = -1
            removeTiles()
            scrollX = 0
            contentExtent = 0
            statsOverlay.reset()
        }
        if state.engine.usesWidgetSandbox {
            bubbleAppearance = appearance
            self.maxWidth = maxWidth
            if canOwnTwidget {
                attachTwidget()
            } else {
                attachTwidgetSpace()
            }
            updateVisibility()
            return
        }
        detachTwidget()
        self.bubbleAppearance = appearance
        self.maxWidth = maxWidth
        let key = state.renderKey(width: maxWidth, appearance: appearance, scale: backingScale)
        if let rendering = rendering, rendering.key == key {
            apply(rendering, transition: nil)
        } else if currentKey != key {
            scheduleRender()
        }
        updateVisibility()
    }

    private func detach() {
        if let state = state {
            if state.twidgetHostChangedOwner === self {
                state.twidgetHostChanged = nil
                state.twidgetHostChangedOwner = nil
                NotificationCenter.default.post(name: HTMLBubbleView.twidgetReleased, object: state)
            }
            if let observer = observer {
                state.removeObserver(observer)
            }
            if state.visibility === self {
                state.visibility = nil
            }
        }
        observer = nil
        state = nil
        detachTwidget()
    }

    private var backingScale: CGFloat {
        return window?.backingScaleFactor ?? System.backingScale
    }

    private func contentDidChange() {
        if state?.engine.usesWidgetSandbox == true {
            reportTwidgetSize()
            return
        }
        scheduleRender()
    }

    private func attachTwidget() {
        guard let state = state, let appearance = bubbleAppearance else {
            return
        }
        let bubble = state.twidgetBubble(appearance: appearance, width: maxWidth)
        if let color = appearance.textSelectionColor {
            state.twidgetSelectionColor = color
        }
        state.twidgetSelectionChanged = { [weak self] selected in
            if selected, let self = self {
                self.window?.makeFirstResponder(self)
            }
        }
        if let previous = state.twidgetHostChangedOwner as? HTMLBubbleView, previous !== self, previous.state === state, previous.isDisplayed {
            previous.freezeTwidget(state.captureTwidgetSnapshot())
        }
        state.twidgetHostChangedOwner = self
        state.visibility = self
        state.twidgetHostChanged = { [weak self] in
            self?.attachTwidgetHost()
        }
        attachTwidgetSpace()
        bubble.slot.setNeedsUpdate()
        attachTwidgetHost()
    }

    private var isDisplayed: Bool {
        return window != nil && !isHiddenOrHasHiddenAncestor
    }

    private var canOwnTwidget: Bool {
        guard let state = state, let owner = state.twidgetHostChangedOwner as? HTMLBubbleView, owner !== self, owner.state === state else {
            return true
        }
        return isDisplayed || !owner.isDisplayed
    }

    static let twidgetReleased = Notification.Name("HTMLBubbleView.twidgetReleased")

    private func freezeTwidget(_ snapshot: HTMLTwidgetSnapshot?) {
        guard let snapshot else {
            return
        }
        if twidgetContainer.superview !== self {
            addSubview(twidgetContainer)
        }
        twidgetContainer.frame = contentBounds
        twidgetView = twidgetContainer
        if twidgetSnapshotLayer.superlayer == nil {
            twidgetSnapshotLayer.anchorPoint = .zero
            twidgetContainer.layer?.addSublayer(twidgetSnapshotLayer)
        }
        twidgetSnapshotLayer.frame = twidgetContainer.bounds
        snapshot.install(in: twidgetSnapshotLayer)
        shownTwidgetSnapshot = snapshot
    }

    private func releaseTwidgetIfHidden() {
        guard let state = state, state.twidgetHostChangedOwner === self, !isDisplayed else {
            return
        }
        NotificationCenter.default.post(name: HTMLBubbleView.twidgetReleased, object: state)
    }

    @objc private func twidgetReleasedNotification(_ notification: Notification) {
        reclaimTwidget()
    }

    private func reclaimTwidget() {
        guard let state = state, state.engine.usesWidgetSandbox, isDisplayed, state.twidgetHostChangedOwner !== self, canOwnTwidget else {
            return
        }
        attachTwidget()
    }

    func isTwidgetShown(outside scrollView: NSScrollView) -> Bool {
        return isDisplayed && enclosingScrollView !== scrollView
    }

    private func attachTwidgetSpace() {
        if let state = state, let table = enclosingScrollView as? TableView {
            _ = HTMLTwidgetTableSpace.space(for: table, engine: state.engine)
        }
    }

    private func updateTwidgetSnapshot() {
        guard let state = state, state.engine.usesWidgetSandbox else {
            return
        }
        if !state.twidgetReady, let snapshot = state.twidgetSnapshot {
            if twidgetContainer.superview !== self {
                addSubview(twidgetContainer)
            }
            twidgetContainer.frame = contentBounds
            twidgetView = twidgetContainer
            if twidgetSnapshotLayer.superlayer == nil {
                twidgetSnapshotLayer.anchorPoint = .zero
                twidgetContainer.layer?.addSublayer(twidgetSnapshotLayer)
            }
            twidgetSnapshotLayer.frame = twidgetContainer.bounds
            if shownTwidgetSnapshot !== snapshot {
                snapshot.install(in: twidgetSnapshotLayer)
                shownTwidgetSnapshot = snapshot
            }
            state.twidgetSnapshotShown()
        } else if shownTwidgetSnapshot != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            twidgetSnapshotLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
            twidgetSnapshotLayer.removeFromSuperlayer()
            CATransaction.commit()
            shownTwidgetSnapshot = nil
        }
    }

    private func attachTwidgetHost() {
        guard state?.twidgetHostChangedOwner === self else {
            return
        }
        updateTwidgetSnapshot()
        defer { endCrossfadeIfReady() }
        guard let state = state, let host = state.twidgetHost else {
            if let view = twidgetView, view.superview === self {
                twidgetContainer.subviews.forEach { $0.removeFromSuperview() }
            }
            return
        }
        if twidgetContainer.superview !== self {
            addSubview(twidgetContainer)
        }
        twidgetContainer.frame = contentBounds
        if host.view.superview !== twidgetContainer {
            twidgetContainer.subviews.forEach { $0.removeFromSuperview() }
            twidgetContainer.addSubview(host.view)
        }
        host.view.frame = twidgetContainer.bounds
        host.view.autoresizingMask = [.width, .height]
        twidgetView = twidgetContainer
        reportTwidgetSize()
    }

    private func detachTwidget() {
        if let state = state, state.twidgetHostChangedOwner === self {
            state.twidgetHostChanged = nil
            state.twidgetHostChangedOwner = nil
        }
        if let view = twidgetView, view.superview === self {
            view.removeFromSuperview()
            twidgetContainer.subviews.forEach { $0.removeFromSuperview() }
        }
        twidgetView = nil
        if shownTwidgetSnapshot != nil {
            twidgetSnapshotLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
            twidgetSnapshotLayer.removeFromSuperlayer()
            shownTwidgetSnapshot = nil
        }
    }

    private func reportTwidgetSize() {
        guard let state = state, state.twidgetHostChangedOwner === self else {
            return
        }
        endCrossfadeIfReady()
        let size = state.twidgetSize(width: maxWidth)
        if size != contentBounds.size {
            onContentChanged?(size, false)
        }
    }

    private var contentBounds: CGRect {
        let reserved = state?.statsReservedHeight ?? 0
        return CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - reserved))
    }

    public var isHTMLBubbleVisible: Bool {
        guard let window = window, window.occlusionState.contains(.visible) else {
            return false
        }
        if let clip = enclosingScrollView?.contentView {
            return bounds.intersects(convert(clip.bounds, from: clip))
        }
        return !visibleRect.isEmpty
    }

    private func updateVisibility() {
        if state?.engine.usesWidgetSandbox == true {
            state?.twidgetNeedsUpdate()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            finishTransition()
        }
        NotificationCenter.default.removeObserver(self)
        releaseTwidgetIfHidden()
        updateStatsTimer()
        if let window = window {
            NotificationCenter.default.addObserver(self, selector: #selector(statsOverlayNotification(_:)), name: HTMLBubbleStatsOverlay.didChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(serviceStateNotification(_:)), name: TwidgetRemoteRendering.serviceStateChanged, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(visibilityNotification(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            if let state, state.engine.usesWidgetSandbox {
                NotificationCenter.default.addObserver(self, selector: #selector(twidgetReleasedNotification(_:)), name: HTMLBubbleView.twidgetReleased, object: state)
                attachTwidgetSpace()
                reclaimTwidget()
            }
            if let clip = enclosingScrollView?.contentView {
                NotificationCenter.default.addObserver(self, selector: #selector(visibilityNotification(_:)), name: NSView.boundsDidChangeNotification, object: clip)
                if let document = clip.documentView {
                    NotificationCenter.default.addObserver(self, selector: #selector(visibilityNotification(_:)), name: NSView.frameDidChangeNotification, object: document)
                }
            }
        }
        updateVisibility()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        reclaimTwidget()
    }

    private func updateStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
        guard window != nil, HTMLBubbleStatsOverlay.isEnabled(for: state) else {
            statsOverlay.reset()
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: { [weak self] in
            self?.updateStats()
        }, queue: Queue.mainQueue())
        statsTimer = timer
        timer.start()
    }
    
    @objc private func statsOverlayNotification(_ notification: Notification) {
        updateStatsTimer()
        if let state = state {
            let size = state.engine.usesWidgetSandbox ? state.twidgetSize(width: maxWidth) : currentSize
            if size.height > 0 {
                onContentChanged?(size, false)
            }
        }
        needsLayout = true
    }
    
    private func updateStats() {
        guard HTMLBubbleStatsOverlay.isEnabled(for: state) else {
            statsOverlay.reset()
            return
        }
        guard let state = state, isHTMLBubbleVisible else {
            return
        }
        let bitmapBytes = currentTiles.reduce(0) { $0 + $1.byteCount }
        statsOverlay.update(state: state, bitmapBytes: bitmapBytes, bounds: bounds, scale: backingScale)
    }

    @objc private func visibilityNotification(_ notification: Notification) {
        updateVisibility()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if currentKey != nil {
            scheduleRender()
        }
    }

    private func scheduleRender() {
        guard let state = state, let appearance = bubbleAppearance, maxWidth > 0 else {
            return
        }
        if rendering {
            renderAgain = true
            return
        }
        rendering = true
        let width = maxWidth
        let scale = backingScale
        let colorSpace = window?.colorSpace?.cgColorSpace
        let applied = appliedVersion
        let previousTiles = currentTiles
        let previousSize = currentSize
        let previous = currentRendering
        renderQueue.async { [weak self] in
            let result = HTMLBubbleRenderer.render(state: state, appearance: appearance, width: width, scale: scale, colorSpace: colorSpace, previous: previous)
            var pending: HTMLBubbleView.PendingTransition?
            if applied >= 0, !previousTiles.isEmpty, let kind = state.transition(after: applied, upTo: result.version), var top = HTMLBubbleDiff.firstChange(old: previousTiles, new: result.tiles) {
                var bottom: CGFloat = 0
                var pinned = false
                if abs(previousSize.height - result.size.height) >= 0.5, HTMLBubbleTransition.opensOrCloses(kind) {
                    let pins = HTMLBubbleView.pinnedEdges(new: result, old: previous, newHeight: result.size.height, oldHeight: previousSize.height, scale: scale)
                    if let pinnedTop = pins.top {
                        top = pinnedTop
                    }
                    if let pinnedBottom = pins.bottom {
                        bottom = pinnedBottom
                        pinned = true
                    } else {
                        bottom = HTMLBubbleDiff.unchangedBottom(old: previousTiles, oldHeight: previousSize.height, new: result.tiles, newHeight: result.size.height, above: top)
                    }
                }
                pending = HTMLBubbleView.PendingTransition(kind: kind, top: top, unchangedBottom: bottom, pinned: pinned)
            }
            DispatchQueue.main.async {
                guard let self = self else {
                    return
                }
                self.rendering = false
                if self.state === state, self.bubbleAppearance == appearance, self.maxWidth == width {
                    var transition: HTMLBubbleView.PendingTransition?
                    if let pending = pending, self.appliedVersion == applied, self.isHTMLBubbleVisible {
                        transition = pending
                    }
                    self.apply(result, transition: transition)
                    let scrollable = result.size.width > width + 0.5
                    let expected = NSMakeSize(min(result.size.width, width), result.size.height + (scrollable ? HTMLBubbleView.scrollIndicatorInset : 0))
                    if expected != self.frame.size {
                        self.onContentChanged?(result.size, transition != nil)
                    }
                }
                if self.renderAgain {
                    self.renderAgain = false
                    self.scheduleRender()
                }
            }
        }
    }

    private static func pinnedEdges(new: HTMLBubbleRendering, old: HTMLBubbleRendering?, newHeight: CGFloat, oldHeight: CGFloat, scale: CGFloat) -> (top: CGFloat?, bottom: CGFloat?) {
        guard let old = old else {
            return (nil, nil)
        }
        func align(_ value: CGFloat) -> CGFloat {
            return (value * scale).rounded() / scale
        }
        var top: CGFloat?
        let headerNew = new.pinTop
        let headerOld = old.pinTop
        if !headerNew.isNull, !headerOld.isNull, abs(headerNew.maxY - headerOld.maxY) < 1 {
            top = align(headerNew.maxY)
        }
        var bottom: CGFloat?
        let footerNew = new.pinBottom
        let footerOld = old.pinBottom
        if !footerNew.isNull, !footerOld.isNull, abs((oldHeight - footerOld.minY) - (newHeight - footerNew.minY)) < 1 {
            bottom = align(newHeight - footerNew.minY)
        }
        return (top, bottom)
    }

    private func apply(_ rendering: HTMLBubbleRendering, transition: HTMLBubbleView.PendingTransition?) {
        currentKey = rendering.key
        appliedVersion = rendering.version
        contentExtent = rendering.size.width
        let scale = backingScale
        let previousTiles = currentTiles
        let previousSize = currentSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if transition != nil || activeTransition.map({ !$0.covers(rendering.size) }) == true {
            finishTransition()
        }
        while tileLayers.count < rendering.tiles.count {
            let tile = CALayer()
            tile.contentsGravity = .resize
            tilesLayer.addSublayer(tile)
            tileLayers.append(tile)
        }
        while tileLayers.count > rendering.tiles.count {
            tileLayers.removeLast().removeFromSuperlayer()
        }
        tilesLayer.frame = CGRect(x: 0, y: 0, width: max(rendering.size.width, 1), height: max(rendering.size.height, 1))
        for (tileLayer, tile) in zip(tileLayers, rendering.tiles) {
            tileLayer.frame = tile.rect
            tileLayer.contentsScale = scale
            if (tileLayer.contents as AnyObject?) !== tile.contents {
                tileLayer.contents = tile.contents
            }
        }
        currentTiles = rendering.tiles
        currentRendering = rendering
        currentSize = rendering.size
        activeTransition?.mirror(rendering.tiles)
        if let transition = transition, !previousTiles.isEmpty {
            if abs(previousSize.height - rendering.size.height) >= 0.5, HTMLBubbleTransition.opensOrCloses(transition.kind) {
                let completion: (HTMLBubbleTransition) -> Void = { [weak self] finished in
                    guard let self = self, self.activeTransition === finished else {
                        return
                    }
                    self.finishTransition()
                }
                stopReveal()
                activeTransition = HTMLBubbleTransition(resizing: previousTiles, oldSize: previousSize, to: rendering.tiles, newSize: rendering.size, unchangedTop: transition.top, unchangedBottom: transition.unchangedBottom, pinned: transition.pinned, contentLayer: contentLayer, tilesLayer: tilesLayer, scale: scale, duration: HTMLBubbleView.resizeDuration, completion: completion)
            } else {
                reveal(kind: transition.kind)
            }
        }
        CATransaction.commit()
        updateScroll()
    }

    private func reveal(kind: String) {
        guard let layer = layer else {
            return
        }
        HTMLBubbleTransition.reveal(layer, kind: kind, size: bounds.size)
    }

    private func stopReveal() {
        layer?.removeAnimation(forKey: "transition.opacity")
        layer?.removeAnimation(forKey: "transition.motion")
    }

    public func layoutTransitionStarted(_ transition: ContainedViewLayoutTransition) {
        activeTransition?.startSlide(transition)
    }

    public func pinContent(_ anchor: TableRowResizeAnchor, transition: ContainedViewLayoutTransition) {
        guard let view = twidgetView, view.superview === self else {
            return
        }
        anchor.pin(view, transition: transition)
    }

    private func finishTransition() {
        activeTransition?.finish()
        activeTransition = nil
    }

    private func removeTiles() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        finishTransition()
        for tile in tileLayers {
            tile.removeFromSuperlayer()
        }
        tileLayers.removeAll()
        currentTiles = []
        currentRendering = nil
        currentSize = .zero
        CATransaction.commit()
    }

    private var maxScrollX: CGFloat {
        return max(0, contentExtent - bounds.width)
    }

    private var isScrollable: Bool {
        return maxScrollX > 0.5
    }

    private func updateScroll() {
        scrollX = min(max(scrollX, 0), maxScrollX)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = bounds
        contentLayer.bounds = CGRect(x: scrollX, y: 0, width: bounds.width, height: bounds.height)
        if isScrollable {
            let track = bounds.width - 4
            let width = max(24, track * bounds.width / contentExtent)
            let x = 2 + (track - width) * (scrollX / maxScrollX)
            indicatorLayer.frame = CGRect(x: x, y: bounds.height - 4, width: width, height: 3)
            indicatorLayer.backgroundColor = theme.chat.grayText(bubbleAppearance?.incoming ?? true, true).withAlphaComponent(0.45).cgColor
            indicatorLayer.isHidden = false
        } else {
            indicatorLayer.isHidden = true
        }
        CATransaction.commit()
    }

    private lazy var unavailableLabel: NSTextField = {
        let label = NSTextField(labelWithString: strings().htmlWidgetStoreWidgetUnavailable)
        label.alignment = .center
        label.font = .normal(13)
        label.textColor = .secondaryLabelColor
        label.isHidden = true
        return label
    }()

    @objc private func serviceStateNotification(_ notification: Notification) {
        updateUnavailableLabel()
    }

    private func updateUnavailableLabel() {
        let show = TwidgetRemoteRendering.inServiceBackoff && state?.engine == .twidget && state?.twidgetHost == nil
        if show, unavailableLabel.superview !== self {
            addSubview(unavailableLabel)
        }
        unavailableLabel.isHidden = !show
        if show {
            let height = unavailableLabel.intrinsicContentSize.height
            unavailableLabel.frame = NSRect(x: 8, y: floor((bounds.height - height) / 2), width: max(bounds.width - 16, 1), height: height)
        }
    }

    public override func layout() {
        super.layout()
        updateUnavailableLabel()
        twidgetView?.frame = contentBounds
        if shownTwidgetSnapshot != nil {
            twidgetSnapshotLayer.frame = contentBounds
        }
        updateScroll()
        updateVisibility()
    }

    public func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        if state?.engine == .twidget, let renderer = state?.twidgetHost?.rendererObject as? TwidgetRendering {
            return renderer.containsHorizontalScrollRegion(at: renderer.view.convert(windowPoint, from: nil))
        }
        return isScrollable && bounds.contains(convert(windowPoint, from: nil))
    }

    public override func scrollWheel(with event: NSEvent) {
        let deltaX = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 8
        guard isScrollable, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            super.scrollWheel(with: event)
            return
        }
        scrollX -= deltaX
        updateScroll()
    }

    public var selectedText: String? {
        return state?.twidgetSelectedText
    }

    public override var acceptsFirstResponder: Bool {
        return true
    }

    public override func resignFirstResponder() -> Bool {
        state?.clearTwidgetSelection()
        return super.resignFirstResponder()
    }

    public var copyProtected = false

    @objc public func copy(_ sender: Any?) {
        if !copyProtected, let text = selectedText {
            copyToClipboard(text)
        }
    }
}

private final class HTMLTwidgetContainer: NSView {
    private var pendingScrollEvents: [NSEvent] = []
    private var scrollDecided = false
    private weak var scrollWidget: NSView?
    private var forwardingToWidget = false

    override var isFlipped: Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = Control.currentInteractionEvent, event.type == .scrollWheel {
            return frame.contains(point) ? self : nil
        }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        if forwardingToWidget || HTMLWidgetTestMode.usesPreviousBehavior {
            superview?.scrollWheel(with: event)
            return
        }
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            route(event, to: horizontalScrollTarget(for: event))
            return
        }
        if scrollDecided && (event.phase.contains(.mayBegin) || event.phase.contains(.began)) {
            scrollDecided = false
            scrollWidget = nil
        }
        if scrollDecided {
            route(event, to: scrollWidget)
            return
        }
        let finishing = event.phase.contains(.ended) || event.phase.contains(.cancelled) || !event.momentumPhase.isEmpty
        if event.scrollingDeltaX == 0 && event.scrollingDeltaY == 0 && !finishing {
            pendingScrollEvents.append(event)
            return
        }
        scrollDecided = true
        scrollWidget = finishing ? nil : horizontalScrollTarget(for: event)
        let events = pendingScrollEvents + [event]
        pendingScrollEvents.removeAll()
        for queued in events {
            route(queued, to: scrollWidget)
        }
    }

    private func horizontalScrollTarget(for event: NSEvent) -> NSView? {
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), let superview = superview, (superview as? HorizontalScrollConsuming)?.consumesHorizontalScroll(atWindowPoint: event.locationInWindow) == true else {
            return nil
        }
        let view = super.hitTest(superview.convert(event.locationInWindow, from: nil))
        return view === self ? nil : view
    }

    private func route(_ event: NSEvent, to widget: NSView?) {
        guard let widget = widget else {
            superview?.scrollWheel(with: event)
            return
        }
        forwardingToWidget = true
        widget.scrollWheel(with: event)
        forwardingToWidget = false
    }
}
