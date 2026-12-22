import SceneSimulation
import PlatformServices
import Metal
import MetalKit
import QuartzCore

public final class RadialDustView {
    private let attach: (CALayer) -> Void
    private var bounds: CGRect { metal.bounds }
    private let metal = CAMetalLayer()
    private var texture: MTLTexture?
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?
    private var timer: Timer?
    private weak var backdrop: NSView?
    private var finished: (() -> Void)?
    private var started: CFTimeInterval = 0
    private var panelRect: CGRect
    private var origin: CGPoint
    private var reach: CGFloat = 1
    private var resolution = SIMD2<UInt32>(1, 1)
    public private(set) var snapshot: CGImage?

    public init(panel: NSView, host: NSView, originView: NSView, origin: CGPoint, cellSize: CGFloat = 1.25, prepareFallback: (() -> Void)? = nil) {
        panelRect = .zero
        self.origin = .zero
        let reduced = Platform.current.accessibility.reduceMotion
        attach = { [weak host] layer in
            host?.wantsLayer = true
            host?.layer?.addSublayer(layer)
        }
        panelRect = host.convert(panel.bounds, from: panel).offsetBy(dx: -host.bounds.minX, dy: -host.bounds.minY)
        let point = host.convert(origin, from: originView)
        self.origin = CGPoint(x: point.x - host.bounds.minX, y: point.y - host.bounds.minY)
        if !host.isFlipped {
            panelRect.origin.y = host.bounds.height - panelRect.maxY
            self.origin.y = host.bounds.height - self.origin.y
        }
        metal.frame = host.bounds
        metal.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        reach = [CGPoint(x: panelRect.minX, y: panelRect.minY), CGPoint(x: panelRect.maxX, y: panelRect.minY), CGPoint(x: panelRect.minX, y: panelRect.maxY), CGPoint(x: panelRect.maxX, y: panelRect.maxY)].map { hypot($0.x - self.origin.x, $0.y - self.origin.y) }.max() ?? 1
        let scale = host.window?.backingScaleFactor ?? 2
        if let image = capture(source: panel, radius: panel.layer?.cornerRadius ?? 0, prepareFallback: prepareFallback) {
            snapshot = image
            if !reduced { prepare(image: image, scale: scale, cellSize: max(1, cellSize)) }
        }
    }

    private func capture(source: NSView, radius: CGFloat, prepareFallback: (() -> Void)?) -> CGImage? {
        source.layoutSubtreeIfNeeded()
        source.displayIfNeeded()
        let rect = source.bounds
        var image: CGImage?
        if let window = source.window, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let capture = unsafeBitCast(symbol, to: Capture.self)
            let screenRect = window.convertToScreen(source.convert(rect, to: nil))
            let screenHeight = Platform.current.screens.primary?.frame.height ?? screenRect.maxY
            let captureRect = CGRect(x: screenRect.minX, y: screenHeight - screenRect.maxY, width: screenRect.width, height: screenRect.height)
            image = capture(captureRect, CGWindowListOption.optionIncludingWindow.rawValue, CGWindowID(window.windowNumber), CGWindowImageOption.bestResolution.union(.boundsIgnoreFraming).rawValue)?.takeRetainedValue()
        }
        if image == nil {
            prepareFallback?()
            if let bitmap = source.bitmapImageRepForCachingDisplay(in: rect) {
                source.cacheDisplay(in: rect, to: bitmap)
                if let context = NSGraphicsContext(bitmapImageRep: bitmap) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    func drawView(_ view: NSView) {
                        guard !view.isHidden else { return }
                        let children = view.subviews
                        if let root = view.layer {
                            let childLayers = Set(children.compactMap { $0.layer.map(ObjectIdentifier.init) })
                            func drawContents(_ layer: CALayer) {
                                guard !layer.isHidden, layer.opacity > 0 else { return }
                                if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                                    let frame = layer.convert(layer.bounds, to: root)
                                    let target = source.convert(frame, from: view)
                                    NSImage(cgImage: contents as! CGImage, size: frame.size).draw(in: target, from: .zero, operation: .sourceOver, fraction: CGFloat(layer.opacity), respectFlipped: true, hints: nil)
                                }
                                for child in layer.sublayers ?? [] where !childLayers.contains(ObjectIdentifier(child)) {
                                    drawContents(child)
                                }
                            }
                            drawContents(root)
                        }
                        children.forEach { drawView($0) }
                    }
                    drawView(source)
                    NSGraphicsContext.restoreGraphicsState()
                }
                image = bitmap.cgImage
            }
        }
        guard let image, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let corner = radius * CGFloat(image.width) / rect.width
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.clip()
        context.draw(image, in: bounds)
        return context.makeImage()
    }


    private func prepare(image: CGImage, scale: CGFloat, cellSize: CGFloat) {
        guard let grid = DustGrid(size: panelRect.size, block: cellSize, limit: 1_048_576),
              let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let texture = try? MTKTextureLoader(device: device).newTexture(cgImage: image, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft]) else { return }
        guard let library = try? device.makeLibrary(source: Self.source, options: nil) else { return }
        let render = MTLRenderPipelineDescriptor()
        render.vertexFunction = library.makeFunction(name: "panelVertex")
        render.fragmentFunction = library.makeFunction(name: "panelFragment")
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
        resolution = grid.resolution
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.presentsWithTransaction = true
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    public func start(backdrop: NSView, firstFrame: (() -> Void)? = nil, completion: @escaping () -> Void) {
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
                    backdrop.subviews.forEach { $0.isHidden = true }
                }
            } else {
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
        let opacity = DustClock.fade(elapsed: elapsed, particles: texture != nil)
        backdrop?.alphaValue = CGFloat(opacity)
        if texture != nil { _ = draw(elapsed: elapsed) }
        if opacity == 0 || backdrop?.window == nil {
            let callback = finished
            cancel()
            callback?()
        }
    }

    private func draw(elapsed: Double) -> Bool {
        let pixels = CGSize(width: bounds.width * metal.contentsScale, height: bounds.height * metal.contentsScale)
        if metal.drawableSize != pixels { metal.drawableSize = pixels }
        guard let pipeline, let queue, let drawable = metal.nextDrawable(), let command = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let uniforms = [SIMD4<Float>(Float(bounds.width), Float(bounds.height), Float(elapsed), Float(reach)), SIMD4(Float(panelRect.minX), Float(panelRect.minY), Float(panelRect.width), Float(panelRect.height)), SIMD4(Float(origin.x), Float(origin.y), Float(resolution.x), Float(resolution.y))]
        encoder.setRenderPipelineState(pipeline)
        let uniformsLength = uniforms.count * MemoryLayout<SIMD4<Float>>.stride
        encoder.setVertexBytes(uniforms, length: uniformsLength, index: 0)
        encoder.setFragmentBytes(uniforms, length: uniformsLength, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Int(resolution.x * resolution.y) + 1)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return false }
        drawable.present()
        return true
    }

    deinit { cancel() }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Pixel { float4 position [[position]]; float2 uv; float alpha; float solid [[flat]]; };
    uint pcg(uint value) {
        uint state = value * 747796405u + 2891336453u;
        uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
        return (word >> 22u) ^ word;
    }
    uint cellSeed(uint2 cell) { return pcg(cell.x ^ pcg(cell.y ^ 0x9e3779b9u)); }
    float random(uint seed, uint stream) { return float(pcg(seed ^ pcg(stream))) * (1.0 / 4294967296.0); }
    float noise(float2 p) {
        int2 cell = int2(floor(p));
        float2 f = fract(p);
        f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        return mix(mix(random(cellSeed(uint2(cell)), 31u), random(cellSeed(uint2(cell + int2(1, 0))), 31u), f.x), mix(random(cellSeed(uint2(cell + int2(0, 1))), 31u), random(cellSeed(uint2(cell + int2(1, 1))), 31u), f.x), f.y);
    }
    float2 curl(float2 p) {
        float e = 0.08;
        return float2(noise(p + float2(0, e)) - noise(p - float2(0, e)), noise(p - float2(e, 0)) - noise(p + float2(e, 0))) / (2.0 * e);
    }
    float2 cellBase(float2 cell, float2 grid, constant float4 *u) {
        uint seed = cellSeed(uint2(cell));
        return u[1].xy + (cell + float2(0.1 + random(seed, 2u) * 0.8, 0.1 + random(seed, 3u) * 0.8)) / grid * u[1].zw;
    }
    float releaseTime(float2 base, uint seed, constant float4 *u) {
        float fraction = clamp(length(base - u[2].xy) / max(1.0, u[0].w), 0.0, 1.0);
        return -log(1.0 - fraction * (1.0 - exp(-1.8))) / 1.8 * 0.4 + 0.01 + random(seed, 7u) * 0.06;
    }
    vertex Pixel panelVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4 *u [[buffer(0)]]) {
        float2 grid = u[2].zw;
        uint index = iid == 0 ? 0 : iid - 1;
        float2 cell = float2(index % uint(grid.x), index / uint(grid.x));
        uint seed = cellSeed(uint2(cell));
        float2 corner = float2(vid & 1, (vid >> 1) & 1);
        float2 base = cellBase(cell, grid, u);
        float2 offset = base - u[2].xy;
        float distance = length(offset);
        float arrival = releaseTime(base, seed, u);
        float age = max(0.0, u[0].z - arrival) * 2.0;
        float angle = (random(seed, 4u) * 2.0 - 1.0) * 0.523598776;
        float2 radial = distance > 0.001 ? offset / distance : float2(1, 0);
        float2 direction = float2(radial.x * cos(angle) - radial.y * sin(angle), radial.x * sin(angle) + radial.y * cos(angle));
        float speed = 190.0 * mix(0.4, 1.6, random(seed, 5u));
        float drag = mix(1.4, 6.0, random(seed, 8u));
        float travel = (1.0 - exp(-age * drag)) / drag;
        float2 motion = direction * speed * travel;
        float2 phase = float2(random(seed, 11u), random(seed, 12u)) * 128.0;
        float2 turbulence = float2(0);
        float stepTime = age / 6.0;
        for (uint i = 0; i < 6; i++) {
            float t = (float(i) + 0.5) * stepTime;
            float2 position = base + direction * speed * (1.0 - exp(-t * drag)) / drag + turbulence;
            float2 field = curl(position * 0.035 + phase + float2(t * 0.7, -t * 0.4));
            field += curl(position * 0.09 + phase * 1.7 + t * 0.8) * 0.35;
            turbulence += field * 85.0 * smoothstep(0.0, 0.18, t) * stepTime;
        }
        motion += turbulence;
        motion.y -= mix(12.0, 30.0, random(seed, 13u)) * age * age;
        float life = mix(0.32, 0.60, random(seed, 9u));
        float fade = 1.0 - smoothstep(life * 0.15, life, age);
        float shrink = sqrt(fade);
        float2 point = base + motion + (corner - 0.5) * u[1].zw / grid * shrink * mix(0.5, 1.6, random(seed, 6u));
        if (iid == 0) point = u[1].xy + corner * u[1].zw;
        Pixel out;
        out.position = float4(point.x / u[0].x * 2.0 - 1.0, 1.0 - point.y / u[0].y * 2.0, 0, 1);
        out.uv = iid == 0 ? corner : (base - u[1].xy) / u[1].zw;
        out.solid = iid == 0 ? 1.0 : 0.0;
        out.alpha = iid == 0 ? 1.0 : fade * step(arrival, u[0].z);
        return out;
    }
    fragment float4 panelFragment(Pixel in [[stage_in]], texture2d<float> image [[texture(0)]], constant float4 *u [[buffer(0)]]) {
        constexpr sampler sampling(filter::nearest, address::clamp_to_edge);
        float alpha = in.alpha;
        if (in.solid > 0.5) {
            float2 grid = u[2].zw;
            float2 cell = min(floor(in.uv * grid), grid - 1.0);
            uint seed = cellSeed(uint2(cell));
            float2 base = cellBase(cell, grid, u);
            float arrival = releaseTime(base, seed, u);
            alpha *= 1.0 - step(arrival, u[0].z);
        }
        return image.sample(sampling, in.uv) * alpha;
    }
    """
}
