import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils
import WidgetSandbox

public final class HTMLInteractiveBubble: HTMLBubbleVisibility, HTMLBubbleRenderMount {
    public private(set) var state: HTMLBubbleState?
    public var view: LoomView { screen.view }
    public var copyProtected = false
    public var onContentChanged: ((NSSize, Bool) -> Void)?

    private let screen: LoomEmbeddedScreen
    private let snapshot = HTMLSnapshotLayer()
    private let stats = HTMLBubbleStatsOverlay()
    private var appearance: HTMLBubbleAppearance?
    private var maxWidth: CGFloat = 0
    private var observer: Int?
    private var releaseObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.state?.twidgetNeedsUpdate() }
    private weak var renderer: NSView?
    private var rendererVersion = 0
    private var rendererKey = ""
    private var wheelRoute: String?
    private var pendingWheelEvents: [NSEvent] = []
    private weak var wheelTarget: NSView?
    private var forwardingWheelToRenderer = false

    public init?() {
        weak var owner: HTMLInteractiveBubble?
        guard let screen = HTMLBubbleView.makeScreen(frame: .zero, placeholder: false, directRenderer: true, media: { element, _ in
            owner?.rendererLeaf(for: element.style.image)
        }) else { return nil }
        self.screen = screen
        owner = self

        view.hostedLayerFilter = { $0.style.image == "html.snapshot" }
        view.hostedLayers = { [snapshot] _ in snapshot }
        view.acceptsFocus = true
        view.pointerTrackingRects = []
        view.claimsHitBeforeSubviews = { [weak self] point in
            Platform.current.input.nativeEvent?.type == .scrollWheel && self?.surfaceContains(point) == true
        }
        view.onHostScrollWheel = { [weak self] event in
            guard let self else { return false }
            self.routeWheel(event)
            return true
        }
        view.horizontalScrollClaim = { [weak self] point in self?.containsHorizontalScrollRegion(at: point) == true }
        view.hostedTextSelection = LoomHostedTextSelection(
            hasSelection: { [weak self] in self?.state?.twidgetSelectedText != nil },
            copy: { [weak self] in self?.copySelection() },
            clear: { [weak self] in self?.state?.clearTwidgetSelection() }
        )
        view.onWindowChange = { [weak self] change in
            guard case let .attachment(window) = change else { return }
            self?.observeWindow(window)
        }
        view.onHostUnhide = { [weak self] in self?.reclaimRenderer() }
        view.onHostLayout = { [weak self] in
            self?.updateServiceState()
            self?.state?.twidgetNeedsUpdate()
        }
        screen.onEvent = { [weak self] name, args in
            guard let self else { return }
            if name == "route" { self.wheelRoute = args.first?.asString }
            if name == "measure", let state = self.state, self.isHTMLBubbleVisible {
                self.screen.view.runtime.handle("sample", [self.stats.sample(state)])
            }
        }
    }

    deinit {
        removeWindowObservers()
        releaseState()
    }

    public func update(state: HTMLBubbleState, appearance: HTMLBubbleAppearance, maxWidth: CGFloat) {
        if self.state !== state {
            releaseState()
            self.state = state
            observeRelease()
            observer = state.addObserver { [weak self] in self?.reportSize() }
            stats.reset()
            view.runtime.handle("reset")
            view.runtime.set("webKit", .bool(state.engine == .webKit))
            observeStats()
        }
        self.appearance = appearance
        self.maxWidth = maxWidth
        if canOwnRenderer {
            claimRenderer()
        } else {
            attachHistory()
            updateServiceState()
        }
        state.twidgetNeedsUpdate()
    }

    public static func hasSelection(in responder: NSResponder?) -> Bool {
        (responder as? LoomView)?.hostedTextSelection?.hasSelection() == true
    }

    public var isHTMLBubbleVisible: Bool {
        guard let window = view.window, Platform.current.application.windowState(window).isVisible else { return false }
        if let clip = view.enclosingScrollView?.contentView {
            return view.bounds.intersects(view.convert(clip.bounds, from: clip))
        }
        return !view.visibleRect.isEmpty
    }

    var widgetHostView: NSView { view }

    func releaseRenderer(snapshot: HTMLTwidgetSnapshot?) {
        setRenderer(nil)
        if let snapshot {
            present(snapshot, frozen: true)
        } else {
            view.updateNow()
        }
    }

    private func releaseState() {
        if let releaseObserver {
            NotificationCenter.default.removeObserver(releaseObserver)
            self.releaseObserver = nil
        }
        let previous = state
        let wasOwner = previous?.twidgetHostChangedOwner === self
        if !rendererKey.isEmpty {
            setRenderer(nil)
            view.updateNow()
        }
        if let previous {
            if wasOwner {
                previous.twidgetHostChangedOwner = nil
            }
            if previous.visibility === self { previous.visibility = nil }
            if let observer { previous.removeObserver(observer) }
        }
        observer = nil
        state = nil
        snapshot.image = nil
        pendingWheelEvents.removeAll()
        wheelTarget = nil
        if wasOwner, let previous {
            NotificationCenter.default.post(name: HTMLBubbleView.twidgetReleased, object: previous)
        }
    }

    private var canOwnRenderer: Bool {
        guard let state, let owner = state.twidgetHostChangedOwner as? HTMLBubbleRenderMount,
              owner !== self, owner.state === state else { return true }
        return isWidgetHostDisplayed || !owner.isWidgetHostDisplayed
    }

    private func claimRenderer() {
        guard let state, let appearance else { return }
        let bubble = state.twidgetBubble(appearance: appearance, width: maxWidth)
        if let color = appearance.textSelectionColor { state.twidgetSelectionColor = color }
        state.twidgetSelectionChanged = { [weak self] selected in
            guard selected, let self else { return }
            self.view.window?.makeFirstResponder(self.view)
        }
        if let owner = state.twidgetHostChangedOwner as? HTMLBubbleRenderMount, owner !== self, owner.state === state {
            owner.releaseRenderer(snapshot: owner.isWidgetHostDisplayed ? state.captureTwidgetSnapshot() : nil)
        }
        state.twidgetHostChangedOwner = self
        state.visibility = self
        attachHistory()
        bubble.slot.setNeedsUpdate()
        refreshRenderer()
    }

    private func reclaimRenderer() {
        guard let state, isWidgetHostDisplayed, state.twidgetHostChangedOwner !== self else { return }
        claimRenderer()
    }

    private func attachHistory() {
        if let state, let history = HTMLTwidgetHistories.history(of: view) {
            _ = HTMLTwidgetTableSpace.space(for: history, engine: state.engine)
        }
    }

    func refreshRenderer() {
        guard let state, state.twidgetHostChangedOwner === self else { return }
        setRenderer(state.twidgetHost?.view)
        present(state.twidgetSnapshot, frozen: false)
        if state.twidgetHost != nil { reportSize() }
    }

    private func setRenderer(_ guest: NSView?) {
        let changed = renderer !== guest || (guest == nil && !rendererKey.isEmpty)
        if changed {
            renderer = guest
            rendererVersion += 1
            rendererKey = guest == nil ? "" : "html.renderer.\(rendererVersion)"
        }
        let runtime = view.runtime
        if runtime.document.state.contains(where: { $0.name == "renderer" }) {
            runtime.set("directRenderer", .bool(true))
            runtime.set("renderer", .string(rendererKey))
        } else if changed {
            let media = view.media
            view.media = nil
            view.media = media
        }
    }

    private func rendererLeaf(for key: String) -> HTMLInteractiveRenderer? {
        guard key == "html.surface", let renderer else { return nil }
        return HTMLInteractiveRenderer(view: renderer)
    }

    private func present(_ image: HTMLTwidgetSnapshot?, frozen: Bool) {
        let runtime = view.runtime
        runtime.set("frozen", .bool(frozen))
        runtime.set("ready", .bool(state?.twidgetReady == true))
        runtime.set("snapshot", .bool(image != nil))
        updateServiceState()
        snapshot.image = snapshot.layer.superlayer == nil ? nil : image
        if !frozen, snapshot.image != nil { state?.twidgetSnapshotShown() }
    }

    private func updateServiceState() {
        view.runtime.set("backoff", .bool(TwidgetRemoteRendering.inServiceBackoff))
        view.runtime.set("attached", .bool(state?.twidgetHost != nil))
        if view.hasPendingUpdate { view.updateNow() }
    }

    private var surface: Element? {
        view.element(withId: "surfaceViewport") ?? view.element(withId: "surface")
    }

    private func reportSize() {
        guard let state, state.twidgetHostChangedOwner === self, let surface else { return }
        let size = state.twidgetSize(width: maxWidth)
        if size != view.rect(of: surface).size { onContentChanged?(size, false) }
    }

    private func observeStats() {
        view.runtime.handle("observe", [
            .bool(state != nil && HTMLBubbleStatsOverlay.isEnabled(for: state)),
            .bool(view.window != nil)
        ])
    }

    private func observeRelease() {
        if let releaseObserver { NotificationCenter.default.removeObserver(releaseObserver) }
        releaseObserver = nil
        if let state, view.window != nil {
            releaseObserver = NotificationCenter.default.addObserver(forName: HTMLBubbleView.twidgetReleased, object: state, queue: nil) { [weak self] _ in
                self?.reclaimRenderer()
            }
        }
    }

    private func observeWindow(_ window: NSWindow?) {
        removeWindowObservers()
        windowWatch.watch(nil)
        if let state, state.twidgetHostChangedOwner === self, !isWidgetHostDisplayed {
            NotificationCenter.default.post(name: HTMLBubbleView.twidgetReleased, object: state)
        }
        observeStats()
        observeRelease()
        if let window {
            windowWatch.watch(window)
            let notifications = NotificationCenter.default
            let visibilityChanged: @Sendable (Notification) -> Void = { [weak self] _ in self?.state?.twidgetNeedsUpdate() }
            windowObservers = [
                notifications.addObserver(forName: HTMLBubbleStatsOverlay.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    self.observeStats()
                    if let state = self.state {
                        let size = state.twidgetSize(width: self.maxWidth)
                        if size.height > 0 { self.onContentChanged?(size, false) }
                    }
                    self.view.needsLayout = true
                },
                notifications.addObserver(forName: TwidgetRemoteRendering.serviceStateChanged, object: nil, queue: nil) { [weak self] _ in
                    self?.updateServiceState()
                }
            ]
            if let clip = view.enclosingScrollView?.contentView {
                windowObservers.append(notifications.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil, using: visibilityChanged))
                if let document = clip.documentView {
                    windowObservers.append(notifications.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: nil, using: visibilityChanged))
                }
            }
            attachHistory()
            reclaimRenderer()
        }
        state?.twidgetNeedsUpdate()
    }

    private func removeWindowObservers() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
    }

    private func copySelection() {
        if !copyProtected, let text = state?.twidgetSelectedText {
            Platform.current.pasteboard.copy(text)
        }
    }

    private func surfaceContains(_ point: CGPoint) -> Bool {
        surface.map { view.rect(of: $0).contains(point) } == true
    }

    private func containsHorizontalScrollRegion(at windowPoint: NSPoint) -> Bool {
        guard state?.engine == .twidget, let renderer = state?.twidgetHost?.rendererObject as? TwidgetRendering else { return false }
        return renderer.containsHorizontalScrollRegion(at: renderer.view.convert(windowPoint, from: nil))
    }

    private func routeWheel(_ event: NSEvent) {
        let single = event.phase.isEmpty && event.momentumPhase.isEmpty
        let starts = event.phase.contains(.mayBegin) || event.phase.contains(.began)
        let point = view.convert(event.locationInWindow, from: nil)
        let continuing = !single && !starts && (wheelTarget != nil || !pendingWheelEvents.isEmpty)
        if forwardingWheelToRenderer || HTMLWidgetTestMode.usesPreviousBehavior || (!surfaceContains(point) && !continuing) {
            view.nextResponder?.scrollWheel(with: event)
            return
        }
        wheelRoute = nil
        view.runtime.handle("wheel", [
            .double(event.scrollingDeltaX), .double(event.scrollingDeltaY), .bool(single),
            .bool(starts),
            .bool(event.phase.contains(.ended) || event.phase.contains(.cancelled) || !event.momentumPhase.isEmpty)
        ])
        if wheelRoute == "continue" {
            forwardWheel(event, to: wheelTarget)
            return
        }
        if wheelRoute == "wait" {
            pendingWheelEvents.append(event)
            return
        }
        let target = wheelRoute == "horizontal" ? horizontalScrollTarget(for: event) : nil
        if single {
            forwardWheel(event, to: target)
            return
        }
        wheelTarget = target
        let events = pendingWheelEvents + [event]
        pendingWheelEvents.removeAll()
        for queued in events { forwardWheel(queued, to: wheelTarget) }
    }

    private func horizontalScrollTarget(for event: NSEvent) -> NSView? {
        guard containsHorizontalScrollRegion(at: event.locationInWindow), let renderer, let parent = renderer.superview else { return nil }
        return renderer.hitTest(parent.convert(event.locationInWindow, from: nil))
    }

    private func forwardWheel(_ event: NSEvent, to target: NSView?) {
        guard let target else {
            view.nextResponder?.scrollWheel(with: event)
            return
        }
        forwardingWheelToRenderer = true
        target.scrollWheel(with: event)
        forwardingWheelToRenderer = false
    }
}

final class HTMLInteractiveRenderer: LoomNativeControl {
    let view: NSView
    init(view: NSView) { self.view = view }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
