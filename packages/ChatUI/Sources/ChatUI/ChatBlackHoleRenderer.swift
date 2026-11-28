import Cocoa
import Metal
import QuartzCore

struct ChatBlackHoleUniforms {
    var color: SIMD4<Float>
    var accent: SIMD4<Float>
    var shadow: SIMD4<Float>
    var center: SIMD2<Float>
    var unit: Float
    var time: Float
    var feed: Float
    var spin: Float
}

final class ChatBlackHoleRenderer {
    static let shared = ChatBlackHoleRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: ChatBlackHoleRenderer.source, options: nil) else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "hole_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "hole_fragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    func encode(_ uniforms: ChatBlackHoleUniforms, into texture: MTLTexture, commandBuffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ChatBlackHoleUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 color;
        float4 accent;
        float4 shadow;
        float2 center;
        float unit;
        float time;
        float feed;
        float spin;
    };

    struct VertexOut {
        float4 position [[position]];
    };

    vertex VertexOut hole_vertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VertexOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return out;
    }

    static float hash(float3 p) {
        p = fract(p * 0.3183099 + 0.1);
        p *= 17.0;
        return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
    }

    static float hash2(float2 p) {
        return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
    }

    static float noise(float3 x) {
        float3 i = floor(x);
        float3 f = fract(x);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(mix(hash(i), hash(i + float3(1, 0, 0)), f.x), mix(hash(i + float3(0, 1, 0)), hash(i + float3(1, 1, 0)), f.x), f.y),
                   mix(mix(hash(i + float3(0, 0, 1)), hash(i + float3(1, 0, 1)), f.x), mix(hash(i + float3(0, 1, 1)), hash(i + float3(1, 1, 1)), f.x), f.y), f.z);
    }

    constant float horizon = 2.6;

    static float sparkles(float r, float theta, float time, float spin) {
        float lane = log(r) * 9.0 + time * 0.9;
        float cell = floor(lane);
        float local = fract(lane);
        float total = 0.0;
        for (int k = -1; k <= 1; k++) {
            float c = cell + float(k);
            float count = 9.0;
            float slot = hash2(float2(c, 3.1));
            float rr = exp((c + 0.5 - time * 0.9) / 9.0);
            float omega = spin * 1.5 * pow(horizon / max(rr, horizon), 1.5);
            float a = theta - omega * time;
            float sector = floor((a / 6.2831853 + 0.5) * count + slot * 7.0);
            float pick = hash2(float2(c, sector));
            if (pick > 0.55) {
                float center = (sector - slot * 7.0 + 0.5) / count - 0.5;
                float da = (a / 6.2831853 - center) * 6.2831853 * rr;
                float dr = (local - 0.5 - float(k)) / 9.0 * rr;
                float size = 0.07 + 0.06 * hash2(float2(sector, c));
                total += exp(-(da * da + dr * dr) / (size * size)) * (0.5 + 0.5 * pick);
            }
        }
        return total;
    }

    fragment float4 hole_fragment(VertexOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        const float2 offsets[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
        float4 result = float4(0.0);
        for (int s = 0; s < 4; s++) {
            float2 d = (in.position.xy + offsets[s] - u.center) / u.unit;
            float r = length(d);
            float theta = atan2(d.y, d.x);
            float edge = smoothstep(horizon - 0.06, horizon + 0.06, r);
            float x = max(0.0, r - horizon);
            float omega = u.spin * 1.5 * pow(horizon / max(r, horizon), 1.5);
            float a = theta - omega * u.time + log(max(r, 1.0)) * 0.9 * u.spin;
            float strokes = noise(float3(cos(a) * 2.5, sin(a) * 2.5, r * 34.0));
            float fine = noise(float3(cos(a) * 6.0, sin(a) * 6.0, r * 70.0 + 11.0));
            float clouds = noise(float3(cos(a) * 1.6 + 4.0, sin(a) * 1.6, r * 1.3));
            float ring = exp(-pow(x / 0.22, 2.0)) * (1.4 + 0.9 * u.feed);
            float glow = exp(-x / 1.05) * (1.25 + 0.4 * u.feed);
            float halo = exp(-x / 2.6) * (0.45 + 0.75 * clouds);
            float texture = 0.55 + 0.9 * strokes * strokes + 0.4 * fine;
            float light = ring + glow * mix(0.85, texture, 0.45) + halo * texture * 0.8;
            light += sparkles(max(r, horizon), theta, u.time, u.spin) * smoothstep(0.0, 0.8, x) * exp(-x / 3.5) * 0.9;
            light *= edge * (1.0 - smoothstep(10.0, 23.5, r));
            float level = 1.0 - exp(-light * 1.4);
            float heat = exp(-x / 1.4);
            float3 hue = mix(u.accent.rgb, u.color.rgb, saturate(heat * 1.15));
            float4 emitted = float4(hue * level, level);
            float4 hole = float4(u.shadow.rgb, 1.0) * u.shadow.a * (1.0 - edge);
            result += hole + emitted * (1.0 - hole.a);
        }
        return result * 0.25 * u.color.a;
    }
    """
}

final class ChatBlackHoleDiskView: NSView {
    var color: NSColor = .white
    var accent: NSColor = .systemPurple
    var shadowColor: NSColor = .black
    var unit: CGFloat = 2.5
    var spin: Float = -1
    var feed: CGFloat = 0
    var time: CFTimeInterval = 0

    private let metalLayer: CAMetalLayer?

    override init(frame frameRect: NSRect) {
        if let renderer = ChatBlackHoleRenderer.shared {
            let layer = CAMetalLayer()
            layer.device = renderer.device
            layer.pixelFormat = .bgra8Unorm
            layer.isOpaque = false
            layer.framebufferOnly = true
            metalLayer = layer
        } else {
            metalLayer = nil
        }
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        return metalLayer ?? super.makeBackingLayer()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    private var backingScale: CGFloat {
        return window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateScale()
    }

    private func updateScale() {
        guard let metalLayer else {
            return
        }
        let scale = backingScale
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
    }

    private static func vector(_ color: NSColor) -> SIMD4<Float> {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return SIMD4(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), Float(rgb.alphaComponent))
    }

    func uniforms(scale: CGFloat) -> ChatBlackHoleUniforms {
        return ChatBlackHoleUniforms(color: ChatBlackHoleDiskView.vector(color), accent: ChatBlackHoleDiskView.vector(accent), shadow: ChatBlackHoleDiskView.vector(shadowColor), center: SIMD2(Float(bounds.width * scale / 2), Float(bounds.height * scale / 2)), unit: Float(unit * scale), time: Float(time), feed: Float(feed), spin: spin)
    }

    func render() {
        guard let metalLayer, bounds.width > 0, let renderer = ChatBlackHoleRenderer.shared, let drawable = metalLayer.nextDrawable(), let buffer = renderer.queue.makeCommandBuffer() else {
            return
        }
        renderer.encode(uniforms(scale: backingScale), into: drawable.texture, commandBuffer: buffer)
        buffer.present(drawable)
        buffer.commit()
    }
}
