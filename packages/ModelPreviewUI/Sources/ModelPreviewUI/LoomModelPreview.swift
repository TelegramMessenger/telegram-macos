import Foundation
import InputDataUI
import LoomCore
import LoomUI
import ModelPreviewScene
import PlatformServices

final class LoomModelPreview: PlatformModelPreview {
    private let document: Document

    init?() {
        guard let document = try? LoomScreenSource.bundled(id: "model.scene", bundle: .module).bundledDocument() else { return nil }
        self.document = document
    }

    func makeModel(_ data: PlatformModelSceneData) -> AnyObject { ModelPreviewScene(data) }

    func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? {
        (model as? ModelPreviewScene)?.picture(document, orbit: orbit, isDark: isDark, size: size, scale: scale)
    }

    func makeInteractiveView() -> PlatformModelPreviewView { LoomModelPreviewView(document) }
}

final class LoomModelPreviewView: PlatformModelPreviewView {
    private let assets = ModelPreviewAssets()
    let view: LoomView
    private var scene: ModelPreviewScene? { assets.scene }
    private var tracking: PlatformObservation?

    var host: PlatformHost { view }
    var onClick: (() -> Void)?, onInteraction: ((Bool) -> Void)?
    var isViewer = false
    private(set) var orbit: PlatformModelCameraState?
    private(set) var isInteracting = false { didSet { onInteraction?(isInteracting) } }
    private(set) var lighting = PlatformModelLighting.studio
    private(set) var isDark = false
    var isWireframe = false { didSet { showModel(scene) } }
    var isAutoRotating = false { didSet { view.publish("turning", .bool(isAutoRotating)) } }
    var backgroundTint: PlatformColor? { didSet { view.publish("backdrop", .string(backgroundTint?.loomSRGBHex ?? "#00000000")) } }
    var previewOpacity: Float {
        get { Float(view.alphaValue) }
        set { view.alphaValue = CGFloat(newValue) }
    }

    init(_ document: Document) {
        view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), models: assets, trust: .app)
        view.backgroundToken = "clear"
        view.onFrameSizeChange = { [weak self] _, _ in self?.fit() }
        view.onHostPrimaryPointer = { [weak self] event, _ in event.platformEvent.map { self?.press($0) == true } == true }
        view.onHostSecondaryPointer = { [weak self] event, _ in
            guard let self, self.isViewer, let event = event.platformEvent else { return false }
            return self.track(event, pans: true, drag: .rightMouseDragged, end: .rightMouseUp)
        }
        view.onHostScrollWheel = { [weak self] event in event.platformEvent.map { self?.scroll($0) == true } == true }
        view.onHostMagnify = { [weak self] event in
            guard let self, self.orbit != nil else { return false }
            if event.platformEvent?.kind == .magnify { self.move { $0.zoom(scale: 1 + Float(event.magnification)) } } else { self.resetCamera() }
            return true
        }
    }

    func currentImage() -> AnyObject? {
        guard let scene, let orbit else { return nil }
        return scene.picture(view.runtime.document, isWireframe: isWireframe, orbit: orbit, lighting: lighting, isDark: isDark, angle: view.runtime.value(of: "angle") ?? 0,
                             size: view.bounds.size, scale: view.hostWindow?.backingScaleFactor ?? 1)?.image
    }

    func set(content: AnyObject?, orbit: PlatformModelCameraState?, lighting: PlatformModelLighting, isDark: Bool, onFirstRender: (() -> Void)?) {
        endTracking()
        let scene = orbit == nil ? nil : content as? ModelPreviewScene
        self.orbit = scene == nil ? nil : orbit
        showModel(scene)
        update(lighting: lighting, isDark: isDark)
        view.publish("angle", 0)
        fit()
        guard let onFirstRender, let scene else { return }
        view.updateNow()
        DispatchQueue.main.async { [weak self] in if self?.scene === scene { onFirstRender() } }
    }

    func update(lighting: PlatformModelLighting, isDark: Bool) {
        (self.lighting, self.isDark) = (lighting, isDark)
        view.publish("look", .string("\(lighting)"))
        view.publish("dark", .bool(isDark))
    }

    func resetCamera() { move(animated: true) { $0.reset() } }

    private func showModel(_ scene: ModelPreviewScene?) {
        view.publish("model", assets.show(scene, isWireframe: isWireframe, orbit: orbit, pixelsHigh: view.bounds.height * (view.hostWindow?.backingScaleFactor ?? 1)))
    }

    private func fit() {
        let size = view.bounds.size
        view.publish("width", .double(Double(size.width)))
        view.publish("height", .double(Double(size.height)))
        move { $0.refit(aspect: size.height > 0 ? Float(size.width / size.height) : 1) }
    }

    private func move(animated: Bool = false, _ change: (inout PlatformModelCameraState) -> Void) {
        guard var next = orbit, let scene else { return }
        change(&next)
        orbit = next
        _ = view.handle("move", [scene.camera(next), .bool(animated)])
        if isWireframe { showModel(scene) }
    }

    func press(_ event: PlatformInputEvent) -> Bool {
        guard event.kind == .mouseDown, orbit != nil else { return orbit != nil }
        if isViewer, event.clickCount == 2 {
            resetCamera()
            return true
        }
        return track(event, pans: !event.modifiers.isDisjoint(with: [.shift, .option, .command]), drag: .mouseDragged, end: .mouseUp)
    }

    func track(_ event: PlatformInputEvent, pans: Bool, drag: PlatformEventKind, end: PlatformEventKind) -> Bool {
        guard event.kind != end, orbit != nil else { return orbit != nil }
        endTracking()
        let start = view.convert(event.locationInWindow, from: nil), clicks = drag == .mouseDragged && event.clickCount == 1
        var last = start, isDragged = false
        isInteracting = true
        tracking = Platform.current.input.monitorLocal([drag, end]) { [weak self] next in
            guard let self else { return next }
            if next.kind == end {
                let click = clicks && !isDragged ? self.onClick : nil
                self.endTracking()
                click?()
                return nil
            }
            let point = self.view.convert(next.locationInWindow, from: nil)
            guard isDragged || hypot(point.x - start.x, point.y - start.y) >= 3 else { return nil }
            let dx = Float(point.x - last.x), dy = Float(point.y - last.y)
            (last, isDragged) = (point, true)
            self.move { if pans { $0.pan(dx: dx, dy: -dy, viewHeight: Float(self.view.bounds.height)) } else { $0.rotate(dx: dx, dy: dy) } }
            return nil
        }
        return true
    }

    private func endTracking() {
        tracking?.cancel()
        tracking = nil
        if isInteracting { isInteracting = false }
    }

    func scroll(_ event: PlatformInputEvent) -> Bool {
        guard orbit != nil, isViewer || !event.modifiers.isDisjoint(with: [.command, .option]) else { return false }
        move { $0.zoom(scale: exp(Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08))) }
        return true
    }
}
