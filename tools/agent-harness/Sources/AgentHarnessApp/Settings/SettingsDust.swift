import AppKit
import Metal
import QuartzCore
import TGUIKit

enum SettingsDustMotion {
    static let start: Float = 0.35
    static let pace: Float = 2.25
    static let band: Float = 0.8
    static let shortest: Float = 0.7
    static let longest: Float = 1.5
    static let slowest: Float = 42
    static let fastest: Float = 84
    static let lift: Float = 60
    static let budget = 360_000

    static func ramp(_ phase: Float, from: Float, to: Float) -> Float {
        let inside = min(max(phase, from), to) - from
        return inside * inside / (2 * (to - from)) + max(phase - to, 0)
    }

    static func age(phase: Float, across: Float) -> Float {
        let from = across / pace
        let to = (across + band) / pace
        return 2 * (ramp(phase, from: from, to: to) - ramp(start, from: from, to: to))
    }

    static var end: Float {
        let from = 1 / pace
        let to = (1 + band) / pace
        return to + longest / 2 - (to - from) / 2 + ramp(start, from: from, to: to)
    }

    static var duration: Double {
        return Double(end - start)
    }

    static var reach: (side: CGFloat, up: CGFloat, down: CGFloat) {
        let side = CGFloat(fastest * longest)
        return (side + 6, side + CGFloat(lift * longest * longest) + 6, CGFloat(fastest * fastest / (4 * lift)) + 6)
    }

    static func cell(_ areas: [NSSize]) -> CGFloat {
        let total = areas.reduce(CGFloat(0)) { $0 + $1.width * $1.height }
        return max(1, (total / CGFloat(budget)).squareRoot())
    }
}

struct SettingsDustUniforms {
    var rect: SIMD4<Float>
    var size: SIMD2<Float>
    var cells: SIMD2<UInt32>
    var phase: Float
    var seed: UInt32
}

final class SettingsDustRenderer {
    private static let lock = NSLock()
    private static var built: SettingsDustRenderer?
    private static var warming = false

    static var shared: SettingsDustRenderer? {
        lock.lock()
        defer { lock.unlock() }
        return built
    }

    static func warm() {
        lock.lock()
        let begins = !warming
        warming = true
        lock.unlock()
        guard begins else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let renderer = SettingsDustRenderer()
            lock.lock()
            built = renderer
            lock.unlock()
        }
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct DustUniforms {
        float4 rect;
        float2 size;
        uint2 cells;
        float phase;
        uint seed;
    };

    struct DustVertex {
        float4 position [[position]];
        float2 uv;
        float alpha;
    };

    static float dustRandom(uint value) {
        value = value * 747796405u + 2891336453u;
        uint word = ((value >> ((value >> 28u) + 4u)) ^ value) * 277803737u;
        word = (word >> 22u) ^ word;
        return float(word) * (1.0 / 4294967296.0);
    }

    static float dustRamp(float phase, float from, float to) {
        float inside = clamp(phase, from, to) - from;
        return inside * inside / (2.0 * (to - from)) + max(phase - to, 0.0);
    }

    vertex DustVertex dustVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant DustUniforms &u [[buffer(0)]]) {
        float2 corner = float2(vid & 1, (vid >> 1) & 1);
        uint column = iid % u.cells.x;
        uint row = iid / u.cells.x;
        float2 cell = u.size / float2(u.cells);
        float across = float(column) / float(u.cells.x);
        float from = across / \(SettingsDustMotion.pace);
        float to = (across + \(SettingsDustMotion.band)) / \(SettingsDustMotion.pace);
        float age = 2.0 * (dustRamp(u.phase, from, to) - dustRamp(\(SettingsDustMotion.start), from, to));
        uint key = iid * 3u + u.seed;
        float direction = dustRandom(key) * 6.2831853;
        float speed = mix(\(SettingsDustMotion.slowest), \(SettingsDustMotion.fastest), dustRandom(key + 1u));
        float life = mix(\(SettingsDustMotion.shortest), \(SettingsDustMotion.longest), dustRandom(key + 2u));
        float2 drift = float2(cos(direction), sin(direction)) * speed * age + float2(0.0, \(SettingsDustMotion.lift) * age * age);
        float2 local = (float2(float(column), float(row)) + corner) * cell;
        float2 spot = (local + drift) / u.size * u.rect.zw + u.rect.xy;
        DustVertex out;
        out.position = float4(spot * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(local.x / u.size.x, 1.0 - local.y / u.size.y);
        out.alpha = clamp(life - age, 0.0, 0.3) / 0.3;
        return out;
    }

    fragment float4 dustFragment(DustVertex in [[stage_in]], texture2d<float> image [[texture(0)]]) {
        constexpr sampler pixels(coord::normalized, address::clamp_to_edge, filter::linear);
        return image.sample(pixels, in.uv) * in.alpha;
    }
    """

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: SettingsDustRenderer.source, options: nil) else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "dustVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "dustFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = true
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

    func makeLayer() -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.presentsWithTransaction = true
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "opacity": NSNull()]
        return layer
    }

    func texture(_ context: CGContext) -> MTLTexture? {
        guard let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: context.width, height: context.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, context.width, context.height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
        return texture
    }

    func draw(_ pieces: [SettingsDustPiece], phase: Float, into layer: CAMetalLayer) {
        guard layer.drawableSize.width >= 1, layer.drawableSize.height >= 1, let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        for piece in pieces {
            var uniforms = SettingsDustUniforms(rect: piece.rect, size: piece.size, cells: piece.cells, phase: phase, seed: piece.seed)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SettingsDustUniforms>.stride, index: 0)
            encoder.setFragmentTexture(piece.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Int(piece.cells.x) * Int(piece.cells.y))
        }
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
    }
}

struct SettingsDustPiece {
    let rect: SIMD4<Float>
    let size: SIMD2<Float>
    let cells: SIMD2<UInt32>
    let seed: UInt32
    let texture: MTLTexture
}

final class SettingsDustView: NSView {
    private let renderer: SettingsDustRenderer
    private let pieces: [SettingsDustPiece]
    private let canvas: CAMetalLayer
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0

    init(frame: NSRect, renderer: SettingsDustRenderer, pieces: [SettingsDustPiece], scale: CGFloat, space: CGColorSpace?) {
        self.renderer = renderer
        self.pieces = pieces
        self.canvas = renderer.makeLayer()
        super.init(frame: frame)
        wantsLayer = true
        canvas.frame = bounds
        canvas.contentsScale = scale
        canvas.drawableSize = NSMakeSize(max(1, (bounds.width * scale).rounded()), max(1, (bounds.height * scale).rounded()))
        canvas.colorspace = space
        layer?.addSublayer(canvas)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    func show(phase: Float) {
        renderer.draw(pieces, phase: phase, into: canvas)
    }

    func play() {
        began = CACurrentMediaTime()
        show(phase: SettingsDustMotion.start)
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let phase = SettingsDustMotion.start + Float(CACurrentMediaTime() - began)
        guard phase < SettingsDustMotion.end, window != nil else {
            end()
            return
        }
        show(phase: phase)
    }

    func end() {
        link?.invalidate()
        link = nil
        removeFromSuperview()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, link != nil {
            end()
        }
    }
}

@MainActor
enum SettingsDust {
    private static var armed: CFTimeInterval?
    private static let patience: CFTimeInterval = 3

    static func arm(now: CFTimeInterval = CACurrentMediaTime()) {
        armed = now
    }

    static func claim(now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        guard let at = armed else { return false }
        armed = nil
        return now - at < patience
    }

    static func veil(for duration: CFTimeInterval, now: CFTimeInterval = CACurrentMediaTime()) {
        veiled = now + duration
    }

    static func isVeiled(now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        return now < veiled
    }

    private static var veiled: CFTimeInterval = 0

    static func reset() {
        armed = nil
        for view in live.allObjects {
            view.end()
        }
    }

    private static let live = NSHashTable<SettingsDustView>.weakObjects()

    @discardableResult
    static func dissolve(_ views: [NSView]) -> SettingsDustView? {
        guard SettingsMotion.enabled, let renderer = SettingsDustRenderer.shared, let window = views.first(where: { $0.window != nil })?.window, let content = window.contentView, window.isVisible, window.occlusionState.contains(.visible) else {
            return nil
        }
        let scale = window.backingScaleFactor
        let covered = isVeiled() || ((window as? Window).map { hasModals($0) } ?? false)
        let shot = covered ? nil : (window as? Window)?.windowImageShot()
        let zoom = shot.map { CGFloat($0.width) / max(1, window.frame.width) } ?? scale
        let space = shot?.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        var parts: [(rect: NSRect, context: CGContext)] = []
        for view in views where view.window === window {
            let seen = view.visibleRect
            guard seen.width >= 4, seen.height >= 4, let space, let rep = view.bitmapImageRepForCachingDisplay(in: seen) else { continue }
            view.cacheDisplay(in: seen, to: rep)
            let rect = view.convert(seen, to: nil)
            let width = Int((rect.width * scale).rounded())
            let height = Int((rect.height * scale).rounded())
            guard width > 0, height > 0, let shape = rep.cgImage, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { continue }
            let whole = CGRect(x: 0, y: 0, width: width, height: height)
            let piece = shot?.cropping(to: CGRect(x: rect.minX * zoom, y: (window.frame.height - rect.maxY) * zoom, width: rect.width * zoom, height: rect.height * zoom).integral)
            if let piece, covers(shape) {
                context.draw(piece, in: whole)
                context.setBlendMode(.destinationIn)
                context.draw(shape, in: whole)
            } else if let piece {
                context.draw(piece, in: whole)
            } else {
                context.draw(shape, in: whole)
            }
            parts.append((rect, context))
        }
        guard !parts.isEmpty else { return nil }
        let reach = SettingsDustMotion.reach
        let bounds = content.convert(content.bounds, to: nil)
        var area = parts[0].rect
        for part in parts.dropFirst() {
            area = area.union(part.rect)
        }
        area = NSMakeRect(area.minX - reach.side, area.minY - reach.down, area.width + reach.side * 2, area.height + reach.down + reach.up).intersection(bounds).integral
        guard area.width >= 1, area.height >= 1 else { return nil }
        let cell = SettingsDustMotion.cell(parts.map(\.rect.size))
        var pieces: [SettingsDustPiece] = []
        for (index, part) in parts.enumerated() {
            guard let texture = renderer.texture(part.context) else { continue }
            let rect = SIMD4<Float>(Float((part.rect.minX - area.minX) / area.width), Float((part.rect.minY - area.minY) / area.height), Float(part.rect.width / area.width), Float(part.rect.height / area.height))
            let cells = SIMD2<UInt32>(UInt32(max(1, (part.rect.width / cell).rounded())), UInt32(max(1, (part.rect.height / cell).rounded())))
            pieces.append(SettingsDustPiece(rect: rect, size: SIMD2(Float(part.rect.width), Float(part.rect.height)), cells: cells, seed: UInt32(truncatingIfNeeded: index &* 7919 &+ Int(CACurrentMediaTime() * 1000)), texture: texture))
        }
        guard !pieces.isEmpty else { return nil }
        let view = SettingsDustView(frame: content.convert(area, from: nil), renderer: renderer, pieces: pieces, scale: scale, space: space)
        var base = views.first(where: { $0.window === window })
        while let above = base?.superview, above !== content {
            base = above
        }
        if covered, let base, base.superview === content {
            content.addSubview(view, positioned: .above, relativeTo: base)
        } else {
            content.addSubview(view)
        }
        live.add(view)
        view.play()
        return view
    }

    private static func covers(_ shape: CGImage) -> Bool {
        guard shape.alphaInfo != .none, shape.alphaInfo != .noneSkipFirst, shape.alphaInfo != .noneSkipLast else { return false }
        let width = 16
        let height = 8
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(shape, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        return (0 ..< width * height).contains { bytes[$0 * 4 + 3] > 24 }
    }
}
