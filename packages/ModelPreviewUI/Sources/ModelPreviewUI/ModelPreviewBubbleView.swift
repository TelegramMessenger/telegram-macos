import Foundation
import FoundationUtils
import InputDataUI
import LoomApp
import LoomUI
import ModelPreviewCore
import ModelPreviewPolicy
import PlatformServices

final class ModelPreviewLivePool {
    static let shared = ModelPreviewLivePool()

    private var view: PlatformModelPreviewView?
    private let owner = ModelPreviewLiveOwner<ModelPreviewBubbleView>()
    private weak var lastHolder: ModelPreviewBubbleView?

    func acquire(for owner: ModelPreviewBubbleView) -> PlatformModelPreviewView? {
        self.owner.transfer(to: owner) { $0.detachLiveView(keepSnapshot: true) }
        lastHolder?.view.updateNow()
        lastHolder = owner
        let view = self.view ?? Platform.current.modelPreview?.makeInteractiveView()
        self.view = view
        return view
    }

    func release(_ view: PlatformModelPreviewView, from owner: ModelPreviewBubbleView) {
        guard self.view === view, self.owner.release(owner) else {
            return
        }
        view.onClick = nil
        view.onInteraction = nil
        view.host.removeFromSuperview()
        view.set(model: nil, orbit: nil, isDark: false)
    }
}

public final class ModelPreviewBubbleView {
    private static let source = LoomScreenSource.bundled(id: "model.preview.bubble", bundle: .module)
    private static let snapshotPrefix = "modelpreview:snapshot:"

    public var openHandler: (() -> Void)?, fetchHandler: (() -> Void)?, fallbackHandler: (() -> Void)?

    private let store: ModelPreviewStore
    private var screen: LoomEmbeddedScreen!
    public var view: LoomView { screen.view }
    private var snapshot: LoomPixelImage?
    private var snapshotRevision = 0
    private var source: ModelPreviewSource?
    private var model: ModelPreviewModel?
    private var orbit: PlatformModelCameraState?, attachedOrbit: PlatformModelCameraState?
    private var failed = false, isDark = false
    private var hover = ModelPreviewHover()
    private var isLoading: Bool { source != nil && model == nil && !failed }
    private var task: Progress?
    private var renderedSize: CGSize = .zero
    private var liveView: PlatformModelPreviewView?
    private var isDelivering = false

    public init(store: ModelPreviewStore = .shared) {
        self.store = store
        let images = LoomChainedImageSource(.prefix(Self.snapshotPrefix), fallback: nil) { [weak self] name, _, _, _, update in
            update(self.flatMap { name == Self.snapshotPrefix + "\($0.snapshotRevision)" ? $0.snapshot : nil }, false)
            return nil
        }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard element.style.image == "modelpreview:live", let live = self?.liveView?.host as? LoomPlatformView else { return nil }
            return LoomViewSlot(LoomLayerSlot(content: live, interactive: true).view)
        }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        screen = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero, images: images, media: media,
                                    automaticallyUpdatesAppearance: false, prefetchImages: false)
        view.autoresizingMask = []
        screen.onEvent = { [weak self] name, arguments in
            guard let self, name == "hover", let hovering = arguments.first?.isTruthy else { return }
            self.updateHover(hovering ? .entered : .exited(interacting: self.liveView?.isInteracting == true))
        }
        view.onFrameSizeChange = { [weak self] _, _ in self?.layout() }
        view.onWindowChange = { [weak self] change in
            if case .attachment = change { self?.windowChanged() }
        }
        view.onHostPrimaryPointer = { [weak self] event, _ in event.platformEvent.flatMap { self?.handle($0) } ?? false }
        view.onHostMagnify = { [weak self] event in event.platformEvent.flatMap { self?.handle($0) } ?? false }
        view.onHostScrollWheel = { [weak view] event in
            view?.nextResponder?.scrollWheel(with: event)
            return true
        }
    }

    deinit {
        task?.cancel()
    }

    public func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: PlatformColor, foregroundColor: PlatformColor, isDark: Bool) {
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

    private func setSnapshot(_ image: LoomPixelImage?) {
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
        guard let source = source, frame.width >= 1, frame.height >= 1, let window = view.hostWindow else {
            return
        }
        let size = frame.size
        task?.cancel()
        renderedSize = size
        task = store.renderPreview(source, size: size, scale: window.backingScaleFactor, isDark: isDark, completion: { [weak self] model, image, isFinal in
            guard let self = self, self.source == source else {
                return
            }
            self.task = nil
            self.failed = model == nil && isFinal
            if let model = model {
                self.model = model
                if self.liveView == nil {
                    self.setSnapshot(image.map { $0.image as! LoomPixelImage })
                    self.orbit = nil
                }
                if self.hover.isInside {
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
        if view.hostWindow == nil {
            task?.cancel()
            task = nil
            updateHover(.windowDetached)
            if isLoading {
                renderedSize = .zero
            }
        } else if source != nil, !failed, snapshot == nil || renderedSize != view.frame.size {
            requestSnapshot()
        }
    }

    private func updateHover(_ event: ModelPreviewHover.Event) {
        switch hover.update(event) {
        case .attach:
            if isLoading, task == nil { requestSnapshot() }
            attachLiveView()
        case .detach:
            detachLiveView(keepSnapshot: true)
        case .keep:
            break
        }
    }

    private func attachLiveView() {
        guard liveView == nil, let model = model, !failed, view.hostWindow != nil else {
            return
        }
        guard let live = ModelPreviewLivePool.shared.acquire(for: self) else { return }
        live.onClick = { [weak self] in
            self?.openHandler?()
        }
        live.onInteraction = { [weak self] interacting in
            if !interacting { self?.updateHover(.interactionEnded) }
        }
        live.previewOpacity = 0
        liveView = live
        view.publish("live", .bool(true))
        view.updateNow()
        live.set(model: model, orbit: orbit, isDark: isDark, onFirstRender: { [weak self, weak live] in
            guard let self = self, let live = live, self.liveView === live else {
                return
            }
            live.previewOpacity = 1
            self.view.publish("shown", .bool(true))
        })
        attachedOrbit = live.orbit
    }

    func detachLiveView(keepSnapshot: Bool) {
        guard let live = liveView else {
            return
        }
        if keepSnapshot, live.orbit != nil, live.orbit != attachedOrbit, live.host.bounds.width > 0, live.host.bounds.height > 0 {
            orbit = live.orbit
            setSnapshot(live.currentImage().map { $0 as! LoomPixelImage })
        }
        attachedOrbit = nil
        view.publish("shown", .bool(false))
        view.publish("live", .bool(false))
        liveView = nil
        ModelPreviewLivePool.shared.release(live, from: self)
    }

    private func handle(_ event: PlatformInputEvent) -> Bool {
        guard !isDelivering else { return false }
        let input: ModelPreviewBubbleInput
        switch event.kind {
        case .mouseDown:
            input = .press(control: event.modifiers.contains(.control))
        case .mouseUp:
            input = .release(control: event.modifiers.contains(.control), clickCount: event.clickCount)
        case .magnify:
            input = .magnify
        default:
            return false
        }
        let action = input.action(hasSource: source != nil, failed: failed) {
            attachLiveView()
            return liveView?.orbit != nil
        }
        switch action {
        case .passThrough: return false
        case .consume: break
        case .deliver:
            isDelivering = true
            liveView?.host.deliver(event)
            isDelivering = false
        case .fetch: fetchHandler?()
        case .fallback: fallbackHandler?()
        }
        return true
    }
}
