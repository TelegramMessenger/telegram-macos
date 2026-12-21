import SceneKit
import InputDataUI
import LoomAppKit; import FoundationUtils
import LoomUI
import ModelPreviewCore

final class ModelPreviewLivePool {
    static let shared = ModelPreviewLivePool()

    private var view: ModelPreviewSceneView?
    private weak var owner: ModelPreviewBubbleView?

    func acquire(for owner: ModelPreviewBubbleView) -> ModelPreviewSceneView {
        if let current = self.owner, current !== owner {
            current.detachLiveView(keepSnapshot: true)
        }
        let view = self.view ?? ModelPreviewSceneView(frame: .zero)
        self.view = view
        self.owner = owner
        return view
    }

    func release(_ view: ModelPreviewSceneView, from owner: ModelPreviewBubbleView) {
        guard self.owner === owner, self.view === view else {
            return
        }
        self.owner = nil
        view.onClick = nil
        view.onInteraction = nil
        view.removeFromSuperview()
        view.set(model: nil, orbit: nil, isDark: false)
    }
}

public final class ModelPreviewBubbleView {
    private static let source = LoomScreenSource.bundled(id: "model.preview.bubble", bundle: .module)
    private static let snapshotPrefix = "modelpreview:snapshot:"

    public var openHandler: (() -> Void)?
    public var fetchHandler: (() -> Void)?
    public var fallbackHandler: (() -> Void)?

    private var screen: LoomEmbeddedScreen!
    public var view: LoomView { screen.view }
    private var snapshot: CGImage?
    private var snapshotRevision = 0
    private var source: ModelPreviewSource?
    private var model: ModelPreviewModel?
    private var orbit: ModelPreviewOrbit?
    private var failed = false
    private var isLoading: Bool { source != nil && model == nil && !failed }
    private var task: ModelPreviewTask?
    private var renderedSize: NSSize = .zero
    private var isDark: Bool = false
    private var liveView: ModelPreviewSceneView?
    private var attachedOrbit: ModelPreviewOrbit?
    private var mouseIsInside: Bool = false

    public init() {
        let images = LoomChainedImageSource(.prefix(Self.snapshotPrefix), fallback: nil) { [weak self] name, _, _, _, update in
            update(self.flatMap { name == Self.snapshotPrefix + "\($0.snapshotRevision)" ? $0.snapshot : nil }, false)
            return nil
        }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard element.style.image == "modelpreview:live", let live = self?.liveView else { return nil }
            return LoomNativeContainer.wrapping(LoomDocumentModalView.HostedControl(view: live))
        }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        screen = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero, images: images, media: media,
                                    automaticallyUpdatesAppearance: false, prefetchImages: false)
        view.autoresizingMask = []
        screen.onEvent = { [weak self] name, arguments in
            guard name == "hover", let hovering = arguments.first?.isTruthy else { return }
            if hovering { self?.mouseEntered() } else { self?.mouseExited() }
        }
        view.onFrameSizeChange = { [weak self] _, _ in self?.layout() }
        view.onWindowChange = { [weak self] change in
            if case .attachment = change { self?.windowChanged() }
        }
        view.onHostPrimaryPointer = { [weak self] event, _ in self?.pointer(event) ?? false }
        view.onHostMagnify = { [weak self] event in self?.magnify(event) ?? false }
        view.onHostScrollWheel = { [weak view] event in
            view?.nextResponder?.scrollWheel(with: event)
            return true
        }
    }

    deinit {
        task?.cancel()
    }

    public func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: NSColor, foregroundColor: NSColor, isDark: Bool) {
        view.publish("fill", .string(backgroundColor.loomSRGBHex))
        view.publish("ink", .string(foregroundColor.loomSRGBHex))

        let themeChanged = self.isDark != isDark
        self.isDark = isDark

        let source = path.map { ModelPreviewSource(path: $0, fileName: fileName, mimeType: mimeType) }
        if source != self.source {
            reset()
            self.source = source
            requestSnapshot()
        } else if themeChanged, source != nil {
            liveView?.update(lighting: .studio, isDark: isDark)
            if liveView == nil {
                requestSnapshot()
            }
        }
        publishState()
    }

    private func reset() {
        task?.cancel()
        task = nil
        detachLiveView(keepSnapshot: false)
        failed = false
        model = nil
        orbit = nil
        renderedSize = .zero
        setSnapshot(nil)
    }

    private func setSnapshot(_ image: CGImage?) {
        snapshot = image
        snapshotRevision += 1
        view.publish("snapshot", .string(image == nil ? "" : Self.snapshotPrefix + "\(snapshotRevision)"))
    }

    private func publishState() {
        view.publish("failed", .bool(failed))
        view.publish("loaded", .bool(model != nil))
    }

    private func requestSnapshot() {
        let frame = view.frame
        guard let source = source, frame.width >= 1, frame.height >= 1, let window = view.window else {
            return
        }
        let size = frame.size
        task?.cancel()
        renderedSize = size
        task = ModelPreviewStore.shared.renderPreview(source, size: size, scale: window.backingScaleFactor, isDark: isDark, completion: { [weak self] model, image, isFinal in
            guard let self = self, self.source == source else {
                return
            }
            self.task = nil
            self.failed = model == nil && isFinal
            if let model = model {
                self.model = model
                if self.liveView == nil {
                    self.setSnapshot(image?._cgImage)
                    self.orbit = nil
                }
                if self.mouseIsInside {
                    self.attachLiveView()
                }
            }
            self.publishState()
        })
    }

    private func layout() {
        if source != nil, liveView == nil, renderedSize != view.frame.size, !failed {
            requestSnapshot()
        }
    }

    private func windowChanged() {
        if view.window == nil {
            task?.cancel()
            task = nil
            detachLiveView(keepSnapshot: true)
            mouseIsInside = false
            if isLoading {
                renderedSize = .zero
            }
        } else if source != nil, !failed, snapshot == nil || renderedSize != view.frame.size {
            requestSnapshot()
        }
    }

    private func mouseEntered() {
        mouseIsInside = true
        if isLoading, task == nil {
            requestSnapshot()
        }
        attachLiveView()
    }

    private func mouseExited() {
        mouseIsInside = false
        if liveView?.isInteracting != true {
            detachLiveView(keepSnapshot: true)
        }
    }

    private func attachLiveView() {
        guard liveView == nil, let model = model, !failed, view.window != nil else {
            return
        }
        let live = ModelPreviewLivePool.shared.acquire(for: self)
        live.onClick = { [weak self] in
            self?.openHandler?()
        }
        live.onInteraction = { [weak self] interacting in
            guard let self = self, !interacting else {
                return
            }
            if !self.mouseIsInside {
                self.detachLiveView(keepSnapshot: true)
            }
        }
        live.layer?.opacity = 0
        liveView = live
        view.publish("live", .bool(true))
        view.updateNow()
        live.set(model: model, orbit: orbit, isDark: isDark, onFirstRender: { [weak self, weak live] in
            guard let self = self, let live = live, self.liveView === live else {
                return
            }
            live.layer?.opacity = 1
            self.view.publish("shown", .bool(true))
        })
        attachedOrbit = live.orbit
    }

    func detachLiveView(keepSnapshot: Bool) {
        guard let live = liveView else {
            return
        }
        if keepSnapshot, live.scene != nil, live.orbit != attachedOrbit, live.bounds.width > 0, live.bounds.height > 0 {
            orbit = live.orbit
            setSnapshot(live.snapshot()._cgImage)
        }
        attachedOrbit = nil
        view.publish("shown", .bool(false))
        view.publish("live", .bool(false))
        liveView = nil
        ModelPreviewLivePool.shared.release(live, from: self)
    }

    private func pointer(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            guard !event.modifierFlags.contains(.control) else { return false }
            attachLiveView()
            if !failed, let liveView = liveView, liveView.orbit != nil {
                liveView.mouseDown(with: event)
            }
            return true
        case .leftMouseUp:
            guard event.clickCount <= 1, !event.modifierFlags.contains(.control) else { return false }
            if source == nil {
                fetchHandler?()
            } else if failed {
                fallbackHandler?()
            }
            return true
        default:
            return false
        }
    }

    private func magnify(_ event: NSEvent) -> Bool {
        guard event.type == .magnify else { return false }
        attachLiveView()
        guard let liveView = liveView, liveView.orbit != nil else { return false }
        liveView.magnify(with: event)
        return true
    }
}
