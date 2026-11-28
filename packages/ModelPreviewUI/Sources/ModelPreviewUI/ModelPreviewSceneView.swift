import Cocoa
import SceneKit
import ModelPreviewCore

public final class ModelPreviewSceneView: SCNView, SCNSceneRendererDelegate {

    public var onClick: (() -> Void)?
    public var onInteraction: ((Bool) -> Void)?
    public var scrollZooms: Bool = false
    public var rightDragPans: Bool = false
    public var doubleClickResets: Bool = false

    public private(set) var model: ModelPreviewModel?
    public private(set) var orbit: ModelPreviewOrbit?
    public private(set) var isInteracting: Bool = false
    public private(set) var lighting: ModelPreviewLighting = .studio
    public private(set) var isDark: Bool = false

    private var stage: ModelPreviewStage?
    private var firstRenderHandler: (() -> Void)? {
        didSet {
            firstRenderLock.lock()
            waitsForFirstRender = firstRenderHandler != nil
            firstRenderLock.unlock()
        }
    }
    private let firstRenderLock = NSLock()
    private var waitsForFirstRender: Bool = false
    private let rotationKey = "autoRotate"

    public var isWireframe: Bool = false {
        didSet {
            if isWireframe {
                debugOptions.insert(.renderAsWireframe)
            } else {
                debugOptions.remove(.renderAsWireframe)
            }
        }
    }

    public var isAutoRotating: Bool = false {
        didSet {
            updateAutoRotation()
        }
    }

    public override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        allowsCameraControl = false
        rendersContinuously = false
        isPlaying = false
        preferredFramesPerSecond = 60
        delegate = self
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func set(model: ModelPreviewModel?, orbit: ModelPreviewOrbit?, lighting: ModelPreviewLighting = .studio, isDark: Bool, onFirstRender: (() -> Void)? = nil) {
        self.lighting = lighting
        self.isDark = isDark
        guard let model = model else {
            self.model = nil
            self.orbit = nil
            self.stage = nil
            self.scene = nil
            self.isPlaying = false
            self.firstRenderHandler = nil
            return
        }
        var orbit = orbit ?? ModelPreviewOrbit(radius: model.radius, aspect: aspect)
        orbit.refit(aspect: aspect)
        let stage = ModelPreviewStage(model: model, orbit: orbit, lighting: lighting, isDark: isDark)
        self.model = model
        self.orbit = orbit
        self.stage = stage
        self.firstRenderHandler = onFirstRender
        self.scene = stage.scene
        self.pointOfView = stage.cameraNode
        updateAutoRotation()
    }

    public func update(lighting: ModelPreviewLighting, isDark: Bool) {
        self.lighting = lighting
        self.isDark = isDark
        stage?.update(lighting: lighting, isDark: isDark)
    }

    public func resetCamera() {
        guard var orbit = orbit else {
            return
        }
        orbit.reset()
        stage?.turntable.eulerAngles = SCNVector3Zero
        update(orbit: orbit, animated: true)
    }

    public func turntableAngle() -> CGFloat {
        return stage?.turntable.presentation.eulerAngles.y ?? 0
    }

    private var aspect: Float {
        guard bounds.height > 0 else {
            return 1
        }
        return Float(bounds.width / bounds.height)
    }

    private func update(orbit: ModelPreviewOrbit, animated: Bool = false) {
        self.orbit = orbit
        if animated {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.25
            stage?.apply(orbit: orbit)
            SCNTransaction.commit()
        } else {
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            stage?.apply(orbit: orbit)
            SCNTransaction.commit()
        }
    }

    private func updateAutoRotation() {
        guard let turntable = stage?.turntable else {
            return
        }
        if isAutoRotating {
            if turntable.action(forKey: rotationKey) == nil {
                turntable.runAction(.repeatForever(.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 14)), forKey: rotationKey)
            }
            isPlaying = true
        } else {
            turntable.removeAction(forKey: rotationKey)
            isPlaying = false
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed, var orbit = orbit, newSize.height > 0 {
            orbit.refit(aspect: Float(newSize.width / newSize.height))
            update(orbit: orbit)
        }
    }

    public func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        firstRenderLock.lock()
        let waits = waitsForFirstRender
        firstRenderLock.unlock()
        guard waits else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let handler = self.firstRenderHandler, self.scene === scene else {
                return
            }
            self.firstRenderHandler = nil
            handler()
        }
    }

    private func setInteracting(_ value: Bool) {
        isInteracting = value
        onInteraction?(value)
    }

    private func track(_ event: NSEvent, pan: Bool, matching mask: NSEvent.EventTypeMask, upType: NSEvent.EventType) -> Bool {
        guard let window = window else {
            return false
        }
        let start = event.locationInWindow
        var last = start
        var dragged = false
        setInteracting(true)
        while let next = window.nextEvent(matching: mask) {
            if next.type == upType {
                break
            }
            let point = next.locationInWindow
            if !dragged, hypot(point.x - start.x, point.y - start.y) < 3 {
                continue
            }
            dragged = true
            let dx = Float(point.x - last.x)
            let dy = Float(point.y - last.y)
            last = point
            guard var orbit = orbit else {
                continue
            }
            if pan {
                orbit.pan(dx: dx, dy: dy, viewHeight: Float(bounds.height))
            } else {
                orbit.rotate(dx: dx, dy: -dy)
            }
            update(orbit: orbit)
        }
        setInteracting(false)
        return dragged
    }

    public override func mouseDown(with event: NSEvent) {
        guard orbit != nil else {
            nextResponder?.mouseDown(with: event)
            return
        }
        if event.clickCount == 2, doubleClickResets {
            resetCamera()
            return
        }
        let pan = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command)
        let dragged = track(event, pan: pan, matching: [.leftMouseDragged, .leftMouseUp], upType: .leftMouseUp)
        if !dragged, event.clickCount == 1 {
            onClick?()
        }
    }

    public override func mouseDragged(with event: NSEvent) {
    }

    public override func mouseUp(with event: NSEvent) {
    }

    public override func rightMouseDown(with event: NSEvent) {
        if rightDragPans, orbit != nil {
            _ = track(event, pan: true, matching: [.rightMouseDragged, .rightMouseUp], upType: .rightMouseUp)
        } else {
            nextResponder?.rightMouseDown(with: event)
        }
    }

    public override func rightMouseUp(with event: NSEvent) {
        if !rightDragPans {
            nextResponder?.rightMouseUp(with: event)
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        let modifierZoom = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
        guard var orbit = orbit, scrollZooms || modifierZoom else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        orbit.zoom(scale: exp(Float(delta) * 0.01))
        update(orbit: orbit)
    }

    public override func magnify(with event: NSEvent) {
        guard var orbit = orbit else {
            nextResponder?.magnify(with: event)
            return
        }
        orbit.zoom(scale: 1 + Float(event.magnification))
        update(orbit: orbit)
    }

    public override func smartMagnify(with event: NSEvent) {
        resetCamera()
    }
}
