import LoomAppKit
import SceneSimulation
import Metal
import Foundation
import PlatformServices

final class ThemeDissolveRenderer {
    static let shared: ThemeDissolveRenderer? = ThemeDissolveRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = ThemeDissolveRenderer.library(device), let pipeline = makeBlendedRenderPipeline(device: device, library: library, vertex: "themeDissolveVertex", fragment: "themeDissolveFragment", destinationAlpha: .oneMinusSourceAlpha) else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    static func library(_ device: MTLDevice) -> MTLLibrary? {
        guard let bundle = sceneEffectsResourceBundle(), let library = try? device.makeDefaultLibrary(bundle: bundle), library.functionNames.contains("themeDissolveVertex") else {
            return nil
        }
        return library
    }

    func texture(_ image: LoomTextureSource) -> MTLTexture? {
        image.upload(to: device, privateStorage: true)
    }

    func encode(_ buffer: MTLCommandBuffer, target: MTLTexture, snapshot: MTLTexture, uniforms: ThemeDissolveUniforms) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        var values = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&values, length: MemoryLayout<ThemeDissolveUniforms>.stride, index: 0)
        encoder.setFragmentTexture(snapshot, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: Int(values.columns) * Int(values.rows))
        encoder.endEncoding()
    }
}

final class ThemeDissolveRun {
    private static var active: [ObjectIdentifier: ThemeDissolveRun] = [:]

    private enum Source {
        case snapshot(LoomTextureSource)
        case metal(ThemeDissolveRenderer, MTLTexture)
    }

    let view: LoomSnapshotSurface
    private let snapshot: LoomTextureSource
    private var source: Source
    private let style: ThemeDissolveStyle
    private let size: CGSize
    private let grid: (block: CGFloat, columns: Int, rows: Int)
    private let seed: Float
    let mirrored: Bool
    private let windowID: ObjectIdentifier
    private let lock = NSLock()
    private var link: LoomDisplayClock?
    private var pacing = DissolvePacing()
    private var finished = false
    private var observers: [NSObjectProtocol] = []

    init(window: MacSnapshotWindow, contentView: MacSnapshotHost, image: LoomTextureSource, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) {
        let scale = window.backingScaleFactor, size = contentView.frame.size
        self.windowID = ObjectIdentifier(window)
        self.mirrored = bubbled ?? !intoDark
        self.snapshot = image
        self.source = .snapshot(image)
        self.style = style
        self.size = size
        self.grid = style.grid(for: size)
        self.seed = Float(UInt32.random(in: 0 ..< 60_000))
        self.view = LoomSnapshotSurface(frame: contentView.bounds, image: image, scale: scale, drawableSize: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
    }

    static func cancel(in window: MacSnapshotWindow) -> Bool {
        guard let run = active[ObjectIdentifier(window)] else { return false }
        run.finish()
        return true
    }

    fileprivate static func begin(in window: MacSnapshotWindow, snapshot: LoomTextureSource, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) -> Bool {
        assert(Thread.isMainThread)
        guard let aligned = alignedSnapshot(snapshot, for: window), let run = make(in: window, snapshot: aligned, style: style, intoDark: intoDark, bubbled: bubbled) else { return false }
        return run.start(in: window)
    }

    fileprivate static func make(in window: MacSnapshotWindow, snapshot: LoomTextureSource, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) -> ThemeDissolveRun? {
        guard ThemeDissolve.isAvailable, let contentView = window.contentHost as? MacSnapshotHost, !contentView.bounds.isEmpty else { return nil }
        return ThemeDissolveRun(window: window, contentView: contentView, image: snapshot, style: style, intoDark: intoDark, bubbled: bubbled)
    }

    static func alignedSnapshot(_ snapshot: LoomTextureSource, for window: MacSnapshotWindow) -> LoomTextureSource? {
        guard let contentView = window.contentHost as? MacSnapshotHost, !contentView.bounds.isEmpty, !contentView.frame.isEmpty else { return nil }
        guard let crop = SnapshotCrop.resolve(pixels: CGSize(width: snapshot.width, height: snapshot.height),
            content: contentView.frame.size, windowHeight: window.frame.height, scale: window.backingScaleFactor) else { return nil }
        switch crop {
        case .unchanged: return snapshot
        case let .region(rect): return snapshot.cropped(to: rect)
        }
    }

    fileprivate func start(in window: MacSnapshotWindow) -> Bool {
        assert(Thread.isMainThread)
        guard let contentView = window.contentHost as? MacSnapshotHost, Self.alignedSnapshot(snapshot, for: window) != nil else { return false }
        _ = Self.cancel(in: window)
        guard startLink(display: Platform.current.screens.screen(for: window.frame)?.displayID) else { return false }
        attach(to: contentView, in: window)
        return true
    }

    fileprivate func cover(_ window: MacSnapshotWindow) -> Bool {
        guard let contentView = window.contentHost as? MacSnapshotHost else {
            return false
        }
        view.attach(to: contentView, resize: true)
        return true
    }

    fileprivate func fadeCover() {
        view.fade(0.25) { [view] in view.surface.removeFromSuperlayer() }
    }

    func attach(to contentView: MacSnapshotHost, in window: MacSnapshotWindow) {
        view.attach(to: contentView)
        Self.active[windowID] = self
        let center = NotificationCenter.default
        for name in [Platform.current.application.notification(.windowDidResize), Platform.current.application.notification(.windowWillClose), Platform.current.application.notification(.windowDidChangeBacking)] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.finish()
            })
        }
        DispatchQueue.main.async { [weak self] in
            self?.signal(.mainFree)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + style.duration) { [weak self] in
            self?.finish()
        }
    }

    private func startLink(display: UInt32?) -> Bool {
        guard let clock = LoomDisplayClock(display: display, frame: { [weak self] in self?.tick(now: $0) }) else { return false }
        lock.lock()
        link = clock
        lock.unlock()
        guard clock.start() else {
            stopLink()
            return false
        }
        return true
    }

    private func signal(_ event: DissolvePacing.Event) {
        lock.lock()
        let ready = !finished && pacing.signal(event, now: ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        if ready {
            if Thread.isMainThread { hideSnapshot() }
            else { DispatchQueue.main.async { [weak self] in self?.hideSnapshot() } }
        }
    }

    private func hideSnapshot() {
        guard !finished else {
            return
        }
        view.hideSnapshot()
    }

    private func tick(now: Double) {
        lock.lock()
        if finished || link == nil || !pacing.canSubmit {
            lock.unlock()
            return
        }
        if case let .snapshot(image) = source {
            lock.unlock()
            guard let renderer = ThemeDissolveRenderer.shared, let texture = renderer.texture(image) else {
                DispatchQueue.main.async { [weak self] in
                    self?.fallBack()
                }
                stopLink()
                return
            }
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            source = .metal(renderer, texture)
        }
        guard case let .metal(renderer, texture) = source,
              let time = pacing.submit(now: now, duration: style.duration) else {
            lock.unlock()
            stopLink()
            return
        }
        let announce = !pacing.presented
        lock.unlock()

        let uniforms = style.uniforms(size: size, block: grid.block, columns: grid.columns, rows: grid.rows, time: time, seed: seed, mirrored: mirrored)
        let presented: (() -> Void)? = announce ? { [weak self] in self?.signal(.presented) } : nil
        view.submit(queue: renderer.queue, encode: { buffer, target in
            renderer.encode(buffer, target: target, snapshot: texture, uniforms: uniforms)
        }, presented: presented) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pacing.complete()
            self.lock.unlock()
        }
    }

    private func stopLink() {
        lock.lock()
        let link = self.link
        self.link = nil
        lock.unlock()
        link?.stop()
    }

    private func fallBack() {
        guard !finished else {
            return
        }
        view.hideRenderer()
        view.fade(0.2) { [weak self] in self?.finish() }
    }

    private func finish() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        view.surface.removeFromSuperlayer()
        if ThemeDissolveRun.active[windowID] === self {
            ThemeDissolveRun.active[windowID] = nil
        }
        stopLink()
    }
}

public enum ThemeDissolve {
    public static var style = ThemeDissolveStyle()

    public static var isAvailable: Bool {
        #if arch(arm64)
        return !Platform.current.accessibility.reduceMotion && MTLCreateSystemDefaultDevice() != nil
        #else
        return false
        #endif
    }

    @discardableResult
    public static func cancel(in window: MacSnapshotWindow) -> Bool {
        assert(Thread.isMainThread)
        return ThemeDissolveRun.cancel(in: window)
    }

    @discardableResult
    public static func start(in window: MacSnapshotWindow, snapshot: LoomTextureSource, intoDark: Bool, bubbled: Bool? = nil) -> Bool {
        return ThemeDissolveRun.begin(in: window, snapshot: snapshot, style: style, intoDark: intoDark, bubbled: bubbled)
    }

    public static func cover(in window: MacSnapshotWindow, snapshot: LoomTextureSource) -> ThemeDissolveCover? {
        assert(Thread.isMainThread)
        let image = ThemeDissolveRun.alignedSnapshot(snapshot, for: window) ?? snapshot
        guard let run = ThemeDissolveRun.make(in: window, snapshot: image, style: .radialFromCenter, intoDark: true, bubbled: nil), run.cover(window) else { return nil }
        return ThemeDissolveCover(window: window, run: run)
    }
}

public final class ThemeDissolveCover {
    private weak var window: MacSnapshotWindow?
    private let run: ThemeDissolveRun
    private var revealed = false

    fileprivate init(window: MacSnapshotWindow, run: ThemeDissolveRun) {
        self.window = window
        self.run = run
    }

    deinit {
        if !revealed {
            run.view.surface.removeFromSuperlayer()
        }
    }

    public func reveal() {
        assert(Thread.isMainThread)
        guard !revealed else {
            return
        }
        revealed = true
        guard let window, run.view.surface.superlayer != nil else {
            run.view.surface.removeFromSuperlayer()
            return
        }
        if !run.start(in: window) {
            run.fadeCover()
        }
    }
}
