import CoreVideo
import Metal
import MetalKit
import QuartzCore
import PlatformServices

struct ThemeDissolveUniforms {
    var viewWidth: Float
    var viewHeight: Float
    var columns: Float
    var rows: Float
    var block: Float
    var time: Float
    var sweep: Float
    var jitter: Float
    var ragged: Float
    var drag: Float
    var kick: Float
    var lifeMin: Float
    var lifeMax: Float
    var seed: Float
    var windX: Float
    var windY: Float
    var speckFraction: Float
    var vanish: Float
    var mirror: Float
    var radial: Float
    var originX: Float
    var originY: Float
}

public struct ThemeDissolveStyle {
    public var sweep: Float = 0.38
    public var jitter: Float = 0.18
    public var ragged: Float = 0.16
    public var drag: Float = 3.9
    public var kick: Float = 125
    public var lifeMin: Float = 0.32
    public var lifeMax: Float = 0.6
    public var windX: Float = -1500
    public var windY: Float = 870
    public var speckFraction: Float = 0.04
    public var vanish: Float = 0.09
    public var block: CGFloat = 2
    public var maxBlocks: Int = 480_000
    public var radial: Bool = false

    public static var radialFromCenter: ThemeDissolveStyle {
        var style = ThemeDissolveStyle()
        style.radial = true
        style.sweep = 0.55
        style.jitter = 0.12
        style.ragged = 0.1
        style.kick = 150
        style.windX = 0
        style.windY = 0
        style.lifeMin = 0.4
        style.lifeMax = 0.75
        return style
    }

    public init() {
    }

    var duration: Double {
        return Double(sweep + lifeMax)
    }

    func grid(for size: CGSize) -> (block: CGFloat, columns: Int, rows: Int) {
        var block = max(1, self.block)
        while true {
            let columns = Int((size.width / block).rounded(.up))
            let rows = Int((size.height / block).rounded(.up))
            if columns * rows <= maxBlocks || block >= 16 {
                return (block, max(1, columns), max(1, rows))
            }
            block += 1
        }
    }

    func uniforms(size: CGSize, block: CGFloat, columns: Int, rows: Int, time: Float, seed: Float, mirrored: Bool) -> ThemeDissolveUniforms {
        return ThemeDissolveUniforms(viewWidth: Float(size.width), viewHeight: Float(size.height), columns: Float(columns), rows: Float(rows), block: Float(block), time: time, sweep: sweep, jitter: jitter, ragged: ragged, drag: drag, kick: kick, lifeMin: lifeMin, lifeMax: lifeMax, seed: seed, windX: windX, windY: windY, speckFraction: speckFraction, vanish: vanish, mirror: mirrored ? 1 : 0, radial: radial ? 1 : 0, originX: Float(size.width / 2), originY: Float(size.height / 2))
    }
}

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

    func texture(_ image: CGImage) -> MTLTexture? {
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false as NSNumber,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
        ]
        return try? MTKTextureLoader(device: device).newTexture(cgImage: image, options: options)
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

final class ThemeDissolveLayer {
    let surface = CALayer()
    let snapshotLayer = CALayer()
    let metalLayer = CAMetalLayer()

    init(frame: NSRect, image: CGImage, scale: CGFloat, drawableSize: CGSize) {
        surface.frame = frame
        surface.zPosition = 10_000
        surface.masksToBounds = true
        let bounds = surface.bounds
        snapshotLayer.frame = bounds
        snapshotLayer.contents = image
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        metalLayer.frame = bounds
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = drawableSize
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.presentsWithTransaction = false
        if #available(macOS 10.13.2, *) {
            metalLayer.maximumDrawableCount = 3
        }
        metalLayer.colorspace = image.colorSpace
        metalLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        surface.addSublayer(snapshotLayer)
        surface.addSublayer(metalLayer)
    }


    func fade(_ duration: TimeInterval, completion: @escaping () -> Void) {
        Platform.current.compositor.begin(animated: nil)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setCompletionBlock(completion)
        surface.opacity = 0
        Platform.current.compositor.commit()
    }

}

final class ThemeDissolveRun {
    private static var active: [ObjectIdentifier: ThemeDissolveRun] = [:]

    private enum Source {
        case snapshot(CGImage)
        case metal(ThemeDissolveRenderer, MTLTexture)
    }

    let view: ThemeDissolveLayer
    private let snapshot: CGImage
    private var source: Source
    private let style: ThemeDissolveStyle
    private let size: CGSize
    private let grid: (block: CGFloat, columns: Int, rows: Int)
    private let seed: Float
    let mirrored: Bool
    private let windowID: ObjectIdentifier
    private let lock = NSLock()
    private var link: CVDisplayLink?
    private var start: Double?
    private var mainIsFree = false
    private var firstPresented = false
    private var inFlight = 0
    private var finished = false
    private var observers: [NSObjectProtocol] = []

    init(window: NSWindow, contentView: NSView, image: CGImage, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) {
        let scale = window.backingScaleFactor, size = contentView.frame.size
        self.windowID = ObjectIdentifier(window)
        self.mirrored = bubbled ?? !intoDark
        self.snapshot = image
        self.source = .snapshot(image)
        self.style = style
        self.size = size
        self.grid = style.grid(for: size)
        self.seed = Float(UInt32.random(in: 0 ..< 60_000))
        self.view = ThemeDissolveLayer(frame: contentView.bounds, image: image, scale: scale, drawableSize: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
    }

    static func cancel(in window: NSWindow) -> Bool {
        guard let run = active[ObjectIdentifier(window)] else { return false }
        run.finish()
        return true
    }

    fileprivate static func begin(in window: NSWindow, snapshot: CGImage, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) -> Bool {
        assert(Thread.isMainThread)
        guard let aligned = alignedSnapshot(snapshot, for: window), let run = make(in: window, snapshot: aligned, style: style, intoDark: intoDark, bubbled: bubbled) else { return false }
        return run.start(in: window)
    }

    fileprivate static func make(in window: NSWindow, snapshot: CGImage, style: ThemeDissolveStyle, intoDark: Bool, bubbled: Bool?) -> ThemeDissolveRun? {
        guard ThemeDissolve.isAvailable, let contentView = window.contentView, !contentView.bounds.isEmpty else { return nil }
        return ThemeDissolveRun(window: window, contentView: contentView, image: snapshot, style: style, intoDark: intoDark, bubbled: bubbled)
    }

    static func alignedSnapshot(_ snapshot: CGImage, for window: NSWindow) -> CGImage? {
        guard let contentView = window.contentView, !contentView.bounds.isEmpty, !contentView.frame.isEmpty else { return nil }
        let scale = window.backingScaleFactor
        let width = contentView.frame.width * scale, height = contentView.frame.height * scale
        guard abs(CGFloat(snapshot.width) - width) <= 2 else { return nil }
        if abs(CGFloat(snapshot.height) - height) <= 2 { return snapshot }
        let titlebar = window.frame.height * scale - height
        guard titlebar > 2, abs(CGFloat(snapshot.height) - window.frame.height * scale) <= 2 else { return nil }
        let inset = titlebar.rounded()
        return snapshot.cropping(to: CGRect(x: 0, y: inset, width: CGFloat(snapshot.width), height: max(1, CGFloat(snapshot.height) - inset)))
    }

    fileprivate func start(in window: NSWindow) -> Bool {
        assert(Thread.isMainThread)
        guard let contentView = window.contentView, Self.alignedSnapshot(snapshot, for: window) != nil else { return false }
        _ = Self.cancel(in: window)
        guard startLink(display: Platform.current.screens.screen(for: window.frame)?.displayID) else { return false }
        attach(to: contentView, in: window)
        return true
    }

    fileprivate func cover(_ window: NSWindow) -> Bool {
        guard let contentView = window.contentView else {
            return false
        }
        view.surface.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.snapshotLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        contentView.wantsLayer = true
        contentView.layer?.addSublayer(view.surface)
        return true
    }

    fileprivate func fadeCover() {
        view.fade(0.25) { [view] in view.surface.removeFromSuperlayer() }
    }

    func attach(to contentView: NSView, in window: NSWindow) {
        contentView.wantsLayer = true
        contentView.layer?.addSublayer(view.surface)
        Self.active[windowID] = self
        let center = NotificationCenter.default
        for name in [Platform.current.application.notification(.windowDidResize), Platform.current.application.notification(.windowWillClose), Platform.current.application.notification(.windowDidChangeBacking)] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.finish()
            })
        }
        DispatchQueue.main.async { [weak self] in
            self?.noteMainIsFree()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + style.duration) { [weak self] in
            self?.finish()
        }
    }

    private func startLink(display: CGDirectDisplayID?) -> Bool {
        var created: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&created) == kCVReturnSuccess, let link = created else {
            return false
        }
        if let display {
            CVDisplayLinkSetCurrentCGDisplay(link, display)
        }
        CVDisplayLinkSetOutputHandler(link) { [self] _, _, output, _, _ in
            self.tick(output: output.pointee)
            return kCVReturnSuccess
        }
        self.link = link
        guard CVDisplayLinkStart(link) == kCVReturnSuccess else {
            self.link = nil
            return false
        }
        return true
    }

    private static let hostSecondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()

    private func noteMainIsFree() {
        lock.lock()
        mainIsFree = true
        let ready = startIfReadyLocked()
        lock.unlock()
        if ready {
            hideSnapshot()
        }
    }

    private func notePresented() {
        lock.lock()
        firstPresented = true
        let ready = startIfReadyLocked()
        lock.unlock()
        if ready {
            DispatchQueue.main.async { [weak self] in
                self?.hideSnapshot()
            }
        }
    }

    private func startIfReadyLocked() -> Bool {
        guard start == nil, mainIsFree, firstPresented, !finished else {
            return false
        }
        start = ProcessInfo.processInfo.systemUptime + 0.035
        return true
    }

    private func hideSnapshot() {
        guard !finished else {
            return
        }
        view.snapshotLayer.contents = nil
    }

    private func tick(output: CVTimeStamp) {
        lock.lock()
        if finished || link == nil || inFlight >= 2 {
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
        let now = Double(output.hostTime) * ThemeDissolveRun.hostSecondsPerTick
        let time = start.map { Float(max(0, now - $0)) } ?? 0
        guard case let .metal(renderer, texture) = source, Double(time) <= style.duration else {
            lock.unlock()
            stopLink()
            return
        }
        inFlight += 1
        let announce = !firstPresented
        lock.unlock()

        guard let drawable = view.metalLayer.nextDrawable(), let buffer = renderer.queue.makeCommandBuffer() else {
            lock.lock()
            inFlight -= 1
            lock.unlock()
            return
        }
        renderer.encode(buffer, target: drawable.texture, snapshot: texture, uniforms: style.uniforms(size: size, block: grid.block, columns: grid.columns, rows: grid.rows, time: time, seed: seed, mirrored: mirrored))
        if announce {
            if #available(macOS 10.15.4, *) {
                drawable.addPresentedHandler { [weak self] _ in
                    self?.notePresented()
                }
            } else {
                buffer.addCompletedHandler { [weak self] _ in
                    self?.notePresented()
                }
            }
        }
        buffer.addCompletedHandler { [weak self] _ in
            guard let self else {
                return
            }
            self.lock.lock()
            self.inFlight -= 1
            self.lock.unlock()
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private func stopLink() {
        lock.lock()
        let link = self.link
        self.link = nil
        lock.unlock()
        if let link {
            let stopping = ThemeDissolveLinkRelease(link)
            DispatchQueue.global(qos: .userInitiated).async {
                stopping.stop()
                DispatchQueue.main.async {
                    stopping.release()
                }
            }
        }
    }

    private func fallBack() {
        guard !finished else {
            return
        }
        view.metalLayer.isHidden = true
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
    public static func cancel(in window: NSWindow) -> Bool {
        assert(Thread.isMainThread)
        return ThemeDissolveRun.cancel(in: window)
    }

    @discardableResult
    public static func start(in window: NSWindow, snapshot: CGImage, intoDark: Bool, bubbled: Bool? = nil) -> Bool {
        return ThemeDissolveRun.begin(in: window, snapshot: snapshot, style: style, intoDark: intoDark, bubbled: bubbled)
    }

    public static func cover(in window: NSWindow, snapshot: CGImage) -> ThemeDissolveCover? {
        assert(Thread.isMainThread)
        let image = ThemeDissolveRun.alignedSnapshot(snapshot, for: window) ?? snapshot
        guard let run = ThemeDissolveRun.make(in: window, snapshot: image, style: .radialFromCenter, intoDark: true, bubbled: nil), run.cover(window) else { return nil }
        return ThemeDissolveCover(window: window, run: run)
    }
}

public final class ThemeDissolveCover {
    private weak var window: NSWindow?
    private let run: ThemeDissolveRun
    private var revealed = false

    fileprivate init(window: NSWindow, run: ThemeDissolveRun) {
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

private final class ThemeDissolveLinkRelease {
    private var link: CVDisplayLink?

    init(_ link: CVDisplayLink) {
        self.link = link
    }

    func stop() {
        if let link {
            CVDisplayLinkStop(link)
        }
    }

    func release() {
        link = nil
    }
}
