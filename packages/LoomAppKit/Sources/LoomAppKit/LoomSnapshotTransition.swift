import MetalKit
import PlatformMac

public protocol LoomSnapshotProgram {
    static var source: String { get }
    static var vertex: String { get }
    static var fragment: String { get }
    static var defaultCellSize: CGFloat { get }
    static func opacity(elapsed: Double, animated: Bool) -> Double
    init?(panel: CGRect, origin: CGPoint, cellSize: CGFloat)
    var instances: Int { get }
    func uniforms(size: CGSize, elapsed: Double) -> [SIMD4<Float>]?
}

open class LoomSnapshotTransition<Program: LoomSnapshotProgram> {
    private var program: Program?
    private let attach: (CALayer) -> Void
    private var bounds: CGRect { metal.bounds }
    private let metal = CAMetalLayer()
    private var texture: MTLTexture?
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?
    private var timer: Timer?
    private weak var backdrop: MacSnapshotHost?
    private var finished: (() -> Void)?
    private var started: CFTimeInterval = 0
    public private(set) var snapshot: CGImage?

    public init(panel: MacSnapshotHost, host: MacSnapshotHost, originView: PlatformHost, origin: CGPoint, cellSize: CGFloat = Program.defaultCellSize, prepareFallback: (() -> Void)? = nil) {
        let reduced = Platform.current.accessibility.reduceMotion
        attach = { [weak host] layer in
            host?.attachSnapshotLayer(layer)
        }
        var panelRect = host.rect(panel.bounds, fromHost: panel).offsetBy(dx: -host.bounds.minX, dy: -host.bounds.minY)
        let point = host.point(origin, fromHost: originView)
        var center = CGPoint(x: point.x - host.bounds.minX, y: point.y - host.bounds.minY)
        if !host.isFlipped {
            panelRect.origin.y = host.bounds.height - panelRect.maxY
            center.y = host.bounds.height - center.y
        }
        metal.frame = host.bounds
        metal.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        let scale = host.snapshotScale
        if let image = panel.transitionImage(prepareFallback: prepareFallback) {
            snapshot = image
            if !reduced, let program = Program(panel: panelRect, origin: center, cellSize: max(1, cellSize)),
               (1...4_194_305).contains(program.instances) {
                self.program = program
                prepare(image: image, scale: scale)
            }
        }
    }

    private func prepare(image: CGImage, scale: CGFloat) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let texture = try? MTKTextureLoader(device: device).newTexture(cgImage: image, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft]) else { return }
        guard let library = try? device.makeLibrary(source: Program.source, options: nil) else { return }
        let render = MTLRenderPipelineDescriptor()
        render.vertexFunction = library.makeFunction(name: Program.vertex)
        render.fragmentFunction = library.makeFunction(name: Program.fragment)
        let color = render.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: render) else { return }
        self.texture = texture
        self.pipeline = pipeline
        self.queue = queue
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.presentsWithTransaction = true
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    public func start(backdrop: MacSnapshotHost, firstFrame: (() -> Void)? = nil, completion: @escaping () -> Void) {
        cancel()
        self.backdrop = backdrop
        finished = completion
        started = ProcessInfo.processInfo.systemUptime
        Platform.current.compositor.begin(animated: false)
        if Platform.current.accessibility.reduceMotion { texture = nil }
        if texture != nil {
            attach(metal)
            if draw(elapsed: 0) {
                if let firstFrame {
                    firstFrame()
                } else {
                    backdrop.hideSnapshotChildren()
                }
            } else {
                metal.removeFromSuperlayer()
                texture = nil
            }
        }
        Platform.current.compositor.commit()
        timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    public func cancel() {
        timer?.invalidate()
        timer = nil
        finished = nil
        metal.removeFromSuperlayer()
    }

    private func tick() {
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        if texture != nil && Platform.current.accessibility.reduceMotion {
            texture = nil
            metal.removeFromSuperlayer()
        }
        let opacity = Program.opacity(elapsed: elapsed, animated: texture != nil)
        backdrop?.alphaValue = CGFloat(opacity)
        if texture != nil { _ = draw(elapsed: elapsed) }
        if opacity == 0 || backdrop?.hostWindow == nil {
            let callback = finished
            cancel()
            callback?()
        }
    }

    private func draw(elapsed: Double) -> Bool {
        guard let program, let uniforms = program.uniforms(size: bounds.size, elapsed: elapsed),
              (1...256).contains(uniforms.count) else { return false }
        let pixels = CGSize(width: bounds.width * metal.contentsScale, height: bounds.height * metal.contentsScale)
        if metal.drawableSize != pixels { metal.drawableSize = pixels }
        guard let pipeline, let queue, let drawable = metal.nextDrawable(), let command = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(pipeline)
        let uniformsLength = uniforms.count * MemoryLayout<SIMD4<Float>>.stride
        encoder.setVertexBytes(uniforms, length: uniformsLength, index: 0)
        encoder.setFragmentBytes(uniforms, length: uniformsLength, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: program.instances)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return false }
        drawable.present()
        return true
    }

    deinit { cancel() }
}
