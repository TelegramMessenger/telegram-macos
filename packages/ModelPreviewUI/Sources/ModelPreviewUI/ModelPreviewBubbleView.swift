import Cocoa
import SceneKit
import TGUIKit
import ModelPreviewCore

final class ModelPreviewLivePool {
    static let shared = ModelPreviewLivePool()

    private var view: ModelPreviewSceneView?
    private weak var owner: ModelPreviewBubbleView?

    func acquire(for owner: ModelPreviewBubbleView) -> ModelPreviewSceneView {
        if let current = self.owner, current !== owner {
            current.detachLiveView(keepSnapshot: true)
        }
        let view: ModelPreviewSceneView
        if let current = self.view {
            view = current
        } else {
            view = ModelPreviewSceneView(frame: .zero)
            self.view = view
        }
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

public final class ModelPreviewBubbleView: View {

    public var openHandler: (() -> Void)?
    public var fetchHandler: (() -> Void)?
    public var fallbackHandler: (() -> Void)?

    private enum State: Equatable {
        case remote
        case loading
        case ready
        case failed
    }

    private let snapshotLayer = CALayer()
    private let iconLayer = CALayer()
    private var source: ModelPreviewSource?
    private var model: ModelPreviewModel?
    private var orbit: ModelPreviewOrbit?
    private var state: State = .remote
    private var task: ModelPreviewTask?
    private var renderedSize: NSSize = .zero
    private var isDark: Bool = false
    private var foregroundColor: NSColor = .gray
    private var liveView: ModelPreviewSceneView?
    private var attachedOrbit: ModelPreviewOrbit?
    private var trackingArea: NSTrackingArea?
    private var mouseIsInside: Bool = false

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        snapshotLayer.contentsGravity = .resizeAspect
        snapshotLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(snapshotLayer)

        iconLayer.contentsGravity = .resizeAspect
        iconLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
        layer?.addSublayer(iconLayer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        task?.cancel()
    }

    public func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: NSColor, foregroundColor: NSColor, isDark: Bool) {
        self.backgroundColor = backgroundColor
        self.foregroundColor = foregroundColor

        let themeChanged = self.isDark != isDark
        self.isDark = isDark

        let source = path.map { ModelPreviewSource(path: $0, fileName: fileName, mimeType: mimeType) }
        if source != self.source {
            reset()
            self.source = source
            if source != nil {
                state = .loading
                requestSnapshot()
            } else {
                state = .remote
            }
        } else if themeChanged, source != nil {
            liveView?.update(lighting: .studio, isDark: isDark)
            if liveView == nil {
                requestSnapshot()
            }
        }
        updateIcon()
        needsLayout = true
    }

    private func reset() {
        task?.cancel()
        task = nil
        detachLiveView(keepSnapshot: false)
        model = nil
        orbit = nil
        renderedSize = .zero
        snapshotLayer.contents = nil
    }

    private func updateIcon() {
        let name: String?
        switch state {
        case .remote:
            name = "cube.transparent"
        case .loading:
            name = snapshotLayer.contents == nil ? "cube.transparent" : nil
        case .failed:
            name = "cube.transparent"
        case .ready:
            name = nil
        }
        if let name = name {
            iconLayer.contents = ModelPreviewIcons.image(name, color: foregroundColor.withAlphaComponent(state == .failed ? 0.35 : 0.7), pointSize: 44)
            iconLayer.isHidden = false
        } else {
            iconLayer.isHidden = true
        }
    }

    private func requestSnapshot() {
        guard let source = source, frame.width >= 1, frame.height >= 1, window != nil else {
            return
        }
        let size = frame.size
        task?.cancel()
        renderedSize = size
        task = ModelPreviewStore.shared.renderPreview(source, size: size, scale: backingScaleFactor, isDark: isDark, completion: { [weak self] model, image, isFinal in
            guard let self = self, self.source == source else {
                return
            }
            self.task = nil
            if let model = model {
                self.model = model
                if self.liveView == nil {
                    self.snapshotLayer.contents = image
                    self.orbit = nil
                }
                self.state = .ready
                if self.mouseIsInside {
                    self.attachLiveView()
                }
            } else if isFinal {
                self.state = .failed
            } else {
                self.state = self.model != nil ? .ready : .loading
            }
            self.updateIcon()
        })
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        snapshotLayer.frame = bounds
        let iconSize = min(64, bounds.height * 0.5)
        iconLayer.frame = NSMakeRect(floor((bounds.width - iconSize) / 2), floor((bounds.height - iconSize) / 2), iconSize, iconSize)
        liveView?.frame = bounds
        if source != nil, liveView == nil, renderedSize != frame.size, state != .failed {
            requestSnapshot()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            task?.cancel()
            task = nil
            detachLiveView(keepSnapshot: true)
            mouseIsInside = false
            if state == .loading {
                renderedSize = .zero
            }
        } else if source != nil, state != .failed, snapshotLayer.contents == nil || renderedSize != frame.size {
            requestSnapshot()
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea = trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        mouseIsInside = true
        if state == .loading, task == nil {
            requestSnapshot()
        }
        attachLiveView()
    }

    public override func mouseExited(with event: NSEvent) {
        mouseIsInside = false
        if liveView?.isInteracting != true {
            detachLiveView(keepSnapshot: true)
        }
    }

    private func attachLiveView() {
        guard liveView == nil, let model = model, state == .ready, window != nil else {
            return
        }
        let view = ModelPreviewLivePool.shared.acquire(for: self)
        view.scrollZooms = false
        view.rightDragPans = false
        view.doubleClickResets = false
        view.frame = bounds
        view.onClick = { [weak self] in
            self?.openHandler?()
        }
        view.onInteraction = { [weak self] interacting in
            guard let self = self, !interacting else {
                return
            }
            if !self.mouseIsInside {
                self.detachLiveView(keepSnapshot: true)
            }
        }
        view.layer?.opacity = 0
        addSubview(view)
        liveView = view
        view.set(model: model, orbit: orbit, isDark: isDark, onFirstRender: { [weak self, weak view] in
            guard let self = self, let view = view, self.liveView === view else {
                return
            }
            view.layer?.opacity = 1
            self.snapshotLayer.isHidden = true
        })
        attachedOrbit = view.orbit
    }

    func detachLiveView(keepSnapshot: Bool) {
        guard let view = liveView else {
            return
        }
        if keepSnapshot, view.scene != nil, view.orbit != attachedOrbit, view.bounds.width > 0, view.bounds.height > 0 {
            orbit = view.orbit
            snapshotLayer.contents = view.snapshot()
        }
        attachedOrbit = nil
        snapshotLayer.isHidden = false
        liveView = nil
        ModelPreviewLivePool.shared.release(view, from: self)
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        if state == .ready {
            attachLiveView()
            if let liveView = liveView, liveView.orbit != nil {
                liveView.mouseDown(with: event)
            }
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard event.clickCount <= 1, !event.modifierFlags.contains(.control) else {
            super.mouseUp(with: event)
            return
        }
        switch state {
        case .remote:
            fetchHandler?()
        case .failed:
            fallbackHandler?()
        case .loading, .ready:
            break
        }
    }

    public override func magnify(with event: NSEvent) {
        if state == .ready {
            attachLiveView()
        }
        if let liveView = liveView, liveView.orbit != nil {
            liveView.magnify(with: event)
        } else {
            super.magnify(with: event)
        }
    }
}
