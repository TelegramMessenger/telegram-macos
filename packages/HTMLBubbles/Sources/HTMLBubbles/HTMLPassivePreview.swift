import Foundation
import InputDataUI
import Localization
import LoomUI
import PlatformServices; import FoundationUtils; import TelegramTheme

public final class HTMLPassivePreview: HTMLBubbleVisibility, HTMLBubbleRendererOwner {
    private static let source = LoomScreenSource.bundled(id: "chat.html.passive-preview", bundle: .module)
    private static let environment = LoomUIEnvironment {
        LoomUIContext(theme: presentation.colors.isDark ? .dark : .light, localize: _NSLocalizedString)
    }

    private let screen: LoomEmbeddedScreen
    private let state: HTMLBubbleState
    private let appearance: HTMLBubbleAppearance
    private let snapshot = HTMLSnapshotLayer()
    private var viewport = CGSize.zero
    private var rendererIndex = 0
    private weak var renderer: LoomHost?
    private var rendererKey = ""
    private var measurementsObserver: Int?
    private var windowObservers: [NSObjectProtocol] = []
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.state.twidgetNeedsUpdate() }

    public var view: LoomView { screen.view }
    public var onContentSizeChanged: ((CGSize) -> Void)?

    public init?(state: HTMLBubbleState, appearance: HTMLBubbleAppearance) {
        guard state.widgetPreview, state.twidgetHostChangedOwner == nil else { return nil }
        weak var owner: HTMLPassivePreview?
        guard let screen = LoomEmbeddedScreen(
            Self.source, environment: Self.environment, account: nil, frame: .zero,
            state: ["webKit": .bool(state.engine == .webKit)],
            media: { element, _ in owner?.rendererLeaf(for: element.style.image) },
            layers: { _ in owner?.snapshot }, rendersInitially: false
        ) else { return nil }
        self.screen = screen
        self.state = state
        self.appearance = appearance
        owner = self

        view.hitTestRegions = []
        view.pointerTrackingRects = []
        view.layer?.masksToBounds = true
        view.hostedLayerFilter = { $0.style.image == "html.preview.snapshot" }
        view.onFrameSizeChange = { [weak self] _, _ in self?.applyViewport() }
        view.onHostLayout = { [weak self] in self?.state.twidgetNeedsUpdate() }
        view.onWindowChange = { [weak self] change in
            guard case let .attachment(window) = change else { return }
            self?.observeWindow(window)
        }
        state.twidgetHostChangedOwner = self
        state.visibility = self
        measurementsObserver = state.addObserver { [weak self] in self?.reportSize() }
    }

    deinit {
        clearWindowObservers()
        if let measurementsObserver { state.removeObserver(measurementsObserver) }
        if state.twidgetHostChangedOwner === self {
            state.twidgetHostChangedOwner = nil
        }
        if state.visibility === self { state.visibility = nil }
    }

    public func update(displaySize: CGSize, viewport: CGSize?) {
        let previousViewport = self.viewport
        if let viewport { self.viewport = viewport }
        if view.frame.size != displaySize { view.setFrameSize(displaySize) }
        applyViewport()
        if self.viewport.width > 0, self.viewport != previousViewport {
            _ = state.twidgetBubble(appearance: appearance, width: self.viewport.width)
            attachWidgetSpace()
            refreshRenderer()
        }
        state.twidgetNeedsUpdate()
    }

    public var isHTMLBubbleVisible: Bool {
        guard let window = view.window, Platform.current.application.windowState(window).isVisible else { return false }
        if let clip = view.enclosingScrollView?.contentView {
            return view.bounds.intersects(view.convert(clip.bounds, from: clip))
        }
        return !view.visibleRect.isEmpty
    }

    private func attachWidgetSpace() {
        if let history = HTMLTwidgetHistories.history(of: view) {
            _ = HTMLTwidgetTableSpace.space(for: history, engine: state.engine)
        }
    }

    private func applyViewport() {
        if viewport.width > 0, viewport.height > 0, view.bounds.size != viewport {
            view.setBoundsSize(viewport)
        }
    }

    private func rendererLeaf(for key: String) -> LoomHostedControl? {
        guard key == rendererKey, let renderer else { return nil }
        return LoomHostedControl(renderer)
    }

    private func reportSize() {
        guard viewport.width > 0 else { return }
        let size = state.twidgetSize(width: viewport.width)
        if size != viewport { onContentSizeChanged?(size) }
    }

    func refreshRenderer() {
        let guest = state.twidgetHost?.view
        if let guest {
            if renderer !== guest {
                renderer = guest
                rendererIndex += 1
                rendererKey = "html.preview.renderer.\(rendererIndex)"
            }
        } else {
            renderer = nil
            rendererKey = ""
        }
        let image = state.twidgetSnapshot
        let runtime = view.runtime
        runtime.set("renderer", .string(rendererKey))
        runtime.set("ready", .bool(state.twidgetReady))
        runtime.set("snapshot", .bool(image != nil))
        runtime.set("backoff", .bool(TwidgetRemoteRendering.inServiceBackoff))
        view.updateNow()
        snapshot.image = snapshot.layer.superlayer == nil ? nil : image
        if snapshot.image != nil { state.twidgetSnapshotShown() }
        if guest != nil { reportSize() }
    }

    private func observeWindow(_ window: LoomHostWindow?) {
        clearWindowObservers()
        windowWatch.watch(nil)
        if let window {
            windowWatch.watch(window)
            let notifications = NotificationCenter.default
            let visibilityChanged: @Sendable (Notification) -> Void = { [weak self] _ in self?.state.twidgetNeedsUpdate() }
            windowObservers = [
                notifications.addObserver(forName: TwidgetRemoteRendering.serviceStateChanged, object: nil, queue: nil) { [weak self] _ in
                    self?.refreshRenderer()
                }
            ]
            if let clip = view.enclosingScrollView?.contentView {
                windowObservers.append(notifications.addObserver(forName: LoomView.boundsDidChangeNotification, object: clip, queue: nil, using: visibilityChanged))
                if let document = clip.documentView {
                    windowObservers.append(notifications.addObserver(forName: LoomView.frameDidChangeNotification, object: document, queue: nil, using: visibilityChanged))
                }
            }
            attachWidgetSpace()
        }
        state.twidgetNeedsUpdate()
    }

    private func clearWindowObservers() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
    }
}
