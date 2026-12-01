import AppKit
import CoreVideo
import Metal
import MetalKit
import QuartzCore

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
        return ThemeDissolveUniforms(viewWidth: Float(size.width), viewHeight: Float(size.height), columns: Float(columns), rows: Float(rows), block: Float(block), time: time, sweep: sweep, jitter: jitter, ragged: ragged, drag: drag, kick: kick, lifeMin: lifeMin, lifeMax: lifeMax, seed: seed, windX: windX, windY: windY, speckFraction: speckFraction, vanish: vanish, mirror: mirrored ? 1 : 0)
    }
}

private final class ThemeDissolveBundleMarker: NSObject {
}

final class ThemeDissolveRenderer {
    static var libraryOverride: ((MTLDevice) -> MTLLibrary?)?

    static let shared: ThemeDissolveRenderer? = ThemeDissolveRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = ThemeDissolveRenderer.library(device) else {
            return nil
        }
        guard let vertex = library.makeFunction(name: "themeDissolveVertex"), let fragment = library.makeFunction(name: "themeDissolveFragment") else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].rgbBlendOperation = .add
        descriptor.colorAttachments[0].alphaBlendOperation = .add
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    private static func resourceBundle() -> Bundle? {
        let name = "DustLayer_DustLayer.bundle"
        for candidate in [Bundle.main.resourceURL, Bundle(for: ThemeDissolveBundleMarker.self).resourceURL, Bundle.main.bundleURL] {
            if let url = candidate?.appendingPathComponent(name), let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return nil
    }

    static func library(_ device: MTLDevice) -> MTLLibrary? {
        if let libraryOverride {
            return libraryOverride(device)
        }
        guard let bundle = resourceBundle() else {
            return nil
        }
        if let library = try? device.makeDefaultLibrary(bundle: bundle), library.functionNames.contains("themeDissolveVertex") {
            return library
        }
        guard let url = bundle.url(forResource: "ThemeDissolveShaders", withExtension: "metal"), let source = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return try? device.makeLibrary(source: source, options: nil)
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

final class ThemeDissolveView: NSView {
    let snapshotLayer = CALayer()
    let metalLayer = CAMetalLayer()

    init(frame: NSRect, image: CGImage, scale: CGFloat) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        snapshotLayer.frame = bounds
        snapshotLayer.contents = image
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.actions = ["contents": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull()]
        metalLayer.frame = bounds
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.presentsWithTransaction = false
        if #available(macOS 10.13.2, *) {
            metalLayer.maximumDrawableCount = 3
        }
        metalLayer.colorspace = image.colorSpace
        metalLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(snapshotLayer)
        layer?.addSublayer(metalLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func accessibilityChildren() -> [Any]? {
        return []
    }
}

final class ThemeDissolveRun {
    private static var active: [ObjectIdentifier: ThemeDissolveRun] = [:]

    let view: ThemeDissolveView
    private let image: CGImage
    private let style: ThemeDissolveStyle
    private let size: CGSize
    private let grid: (block: CGFloat, columns: Int, rows: Int)
    private let seed: Float
    private let mirrored: Bool
    private weak var window: NSWindow?
    private let lock = NSLock()
    private var renderer: ThemeDissolveRenderer?
    private var texture: MTLTexture?
    private var link: CVDisplayLink?
    private var start: Double?
    private var mainIsFree = false
    private var firstPresented = false
    private var inFlight = 0
    private var finished = false
    private var observers: [NSObjectProtocol] = []

    init(window: NSWindow, contentView: NSView, image: CGImage, style: ThemeDissolveStyle, mirrored: Bool) {
        self.window = window
        self.mirrored = mirrored
        self.image = image
        self.style = style
        self.size = contentView.bounds.size
        self.grid = style.grid(for: contentView.bounds.size)
        self.seed = Float(UInt32.random(in: 0 ..< 60_000))
        self.view = ThemeDissolveView(frame: contentView.bounds, image: image, scale: window.backingScaleFactor)
    }

    static func begin(in window: NSWindow, contentView: NSView, image: CGImage, style: ThemeDissolveStyle, mirrored: Bool) -> Bool {
        active[ObjectIdentifier(window)]?.finish()
        let run = ThemeDissolveRun(window: window, contentView: contentView, image: image, style: style, mirrored: mirrored)
        guard run.startLink(display: window.screen?.displayID) else {
            return false
        }
        contentView.addSubview(run.view)
        active[ObjectIdentifier(window)] = run
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.willCloseNotification, NSWindow.didChangeBackingPropertiesNotification] {
            run.observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak run] _ in
                run?.finish()
            })
        }
        DispatchQueue.main.async { [weak run] in
            run?.noteMainIsFree()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + style.duration + 3.0) { [weak run] in
            run?.finish()
        }
        return true
    }

    private func startLink(display: CGDirectDisplayID?) -> Bool {
        var created: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&created) == kCVReturnSuccess, let link = created else {
            return false
        }
        if let display {
            CVDisplayLinkSetCurrentCGDisplay(link, display)
        }
        let context = Unmanaged.passRetained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(link, { _, _, output, _, _, context in
            guard let context else {
                return kCVReturnSuccess
            }
            let run = Unmanaged<ThemeDissolveRun>.fromOpaque(context).takeUnretainedValue()
            run.tick(output: output.pointee)
            return kCVReturnSuccess
        }, context)
        self.link = link
        guard CVDisplayLinkStart(link) == kCVReturnSuccess else {
            self.link = nil
            Unmanaged.passUnretained(self).release()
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
        let ready: Bool
        if !firstPresented {
            firstPresented = true
            ready = startIfReadyLocked()
        } else {
            ready = false
        }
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
        start = CACurrentMediaTime() + 0.035
        return true
    }

    private func hideSnapshot() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.snapshotLayer.isHidden = true
        CATransaction.commit()
    }

    private func tick(output: CVTimeStamp) {
        lock.lock()
        if finished || inFlight >= 2 {
            lock.unlock()
            return
        }
        if renderer == nil || texture == nil {
            lock.unlock()
            guard let renderer = ThemeDissolveRenderer.shared, let texture = renderer.texture(image) else {
                DispatchQueue.main.async { [weak self] in
                    self?.fallBack()
                }
                stopLink()
                return
            }
            lock.lock()
            self.renderer = renderer
            self.texture = texture
        }
        let now = Double(output.hostTime) * ThemeDissolveRun.hostSecondsPerTick
        let time = start.map { Float(max(0, now - $0)) } ?? 0
        if Double(time) > style.duration {
            lock.unlock()
            finish()
            return
        }
        inFlight += 1
        let renderer = self.renderer!
        let texture = self.texture!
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
            CVDisplayLinkStop(link)
            DispatchQueue.main.async {
                Unmanaged.passUnretained(self).release()
            }
        }
    }

    private func fallBack() {
        guard !finished else {
            return
        }
        view.metalLayer.isHidden = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            view.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.finish()
        })
    }

    func finish() {
        lock.lock()
        let wasFinished = finished
        finished = true
        lock.unlock()
        stopLink()
        if wasFinished {
            return
        }
        let cleanup = { [self] in
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers.removeAll()
            view.removeFromSuperview()
            if let window, ThemeDissolveRun.active[ObjectIdentifier(window)] === self {
                ThemeDissolveRun.active[ObjectIdentifier(window)] = nil
            }
        }
        if Thread.isMainThread {
            cleanup()
        } else {
            DispatchQueue.main.async(execute: cleanup)
        }
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        return (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

public enum ThemeDissolve {
    public static var style = ThemeDissolveStyle()

    public static var isAvailable: Bool {
        #if arch(arm64)
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && MTLCreateSystemDefaultDevice() != nil
        #else
        return false
        #endif
    }

    @discardableResult
    public static func start(in window: NSWindow, snapshot: CGImage, intoDark: Bool) -> Bool {
        assert(Thread.isMainThread)
        guard isAvailable, let contentView = window.contentView, !contentView.bounds.isEmpty else {
            return false
        }
        let scale = window.backingScaleFactor
        guard abs(CGFloat(snapshot.width) - contentView.bounds.width * scale) <= 2, abs(CGFloat(snapshot.height) - contentView.bounds.height * scale) <= 2 else {
            return false
        }
        return ThemeDissolveRun.begin(in: window, contentView: contentView, image: snapshot, style: style, mirrored: !intoDark)
    }
}
