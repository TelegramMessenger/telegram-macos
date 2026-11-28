import Cocoa
import Metal
import QuartzCore
import simd
import TelegramTheme

func confirmationThumbColor(progress: CGFloat) -> NSColor {
    let start = theme.colors.accent.usingColorSpace(.sRGB) ?? theme.colors.accent
    let end = theme.colors.redUI.usingColorSpace(.sRGB) ?? theme.colors.redUI
    let fraction = min(max(progress, 0), 1)
    if fraction == 0 { return start }
    if fraction == 1 { return end }
    var hue = end.hueComponent - start.hueComponent
    if hue > 0.5 { hue -= 1 }
    if hue < -0.5 { hue += 1 }
    let saturation = start.saturationComponent + (end.saturationComponent - start.saturationComponent) * fraction
    let brightness = start.brightnessComponent + (end.brightnessComponent - start.brightnessComponent) * fraction
    return NSColor(calibratedHue: (start.hueComponent + hue * fraction + 1).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness, alpha: 1)
}

enum ConfirmationWave {
    static let anticipation = 0.04
    static let duration = anticipation + 0.08

    static func scale(at time: Double) -> CGFloat {
        if time < anticipation {
            let t = max(0, time / anticipation)
            return CGFloat(1 - 0.12 * t * t * (3 - 2 * t))
        }
        let t = min(1, (time - anticipation) / (duration - anticipation))
        return CGFloat(1 - 0.12 * pow(1 - t, 3) + 0.5 * sin(.pi * t) * (1 - t))
    }

}

final class ConfirmationParticles {
    static let overflow: CGFloat = 24
    static let particleQueue = DispatchQueue(label: "LockdownConfirmation.particles", qos: .userInteractive)
    private let births: UnsafeMutableBufferPointer<SIMD4<Float>> = {
        let buffer = UnsafeMutableBufferPointer<SIMD4<Float>>.allocate(capacity: 242)
        buffer.initialize(repeating: SIMD4<Float>(0, -100, 0, 0))
        return buffer
    }()
    private var time: Float = 0
    private var cursor = 1
    private var previousEdge: CGFloat = 0

    func advance(size: CGSize, progress: CGFloat, steps: Int, delta: Double = 1 / 60, reduced: Bool = false, emitting: Bool = true) -> UnsafeBufferPointer<SIMD4<Float>> {
        time += Float(min(delta, 0.05) * Double(steps))
        let edge = progress > 0 ? 23 + (size.width - 46) * progress : 0
        for column in 0..<120 {
            let x = size.width * (CGFloat(column) + 0.5) / 120
            if x >= edge, x < previousEdge {
                births[122 + column] = SIMD4(time, 1, 0, 0)
            } else if x < edge {
                births[122 + column] = SIMD4(0, 0, 0, 0)
            }
        }
        previousEdge = edge
        births[0] = SIMD4(Float(edge), time, Float(progress), reduced ? 1 : 0)
        births[cursor] = SIMD4(Float(edge), time, Float(progress), emitting && !reduced && progress > 0 && progress < 1 ? 1 : 0)
        cursor = cursor % 120 + 1
        return UnsafeBufferPointer(births)
    }

    deinit {
        births.deinitialize()
        births.deallocate()
    }

    func renderForLab(size: CGSize, progress: CGFloat, scale: CGFloat, steps: Int, delta: Double = 1 / 60, reduced: Bool = false, background: NSColor = theme.colors.grayBackground) -> CGImage? {
        let frame = advance(size: size, progress: progress, steps: steps, delta: delta, reduced: reduced)
        guard let renderer = ConfirmationParticleRenderer.shared else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int((size.height + Self.overflow * 2) * scale), mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let texture = renderer.device.makeTexture(descriptor: descriptor), let command = renderer.queue.makeCommandBuffer() else { return nil }
        renderer.encode(frame, size: size, scale: scale, background: background, texture: texture, command: command)
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        let row = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: row * texture.height)
        bytes.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0) }
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

final class ConfirmationParticleRenderer {
    static let shared = ConfirmationParticleRenderer()
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    var captionTexture: MTLTexture?
    var captionRect = CGRect.zero
    private let trackPipeline: MTLRenderPipelineState
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float4 color; float4 view; float4 caption; float4 track; float4 tint; };
    struct Sprite { float4 position [[position]]; float2 local; float alpha; float shade; };
    float hash(float n) { return fract(sin(n * 127.1) * 43758.5453); }
    float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash(i.x + i.y * 57.0), hash(i.x + 1.0 + i.y * 57.0), f.x), mix(hash(i.x + (i.y + 1.0) * 57.0), hash(i.x + 1.0 + (i.y + 1.0) * 57.0), f.x), f.y);
    }
    vertex Sprite trackVertex(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = float2(vid & 1, (vid >> 1) & 1);
        Sprite out;
        out.position = float4(uv * 2.0 - 1.0, 0, 1);
        out.local = uv * u.view.xy;
        out.alpha = 1;
        out.shade = 1;
        return out;
    }
    fragment float4 trackFragment(Sprite in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *births [[buffer(1)]], texture2d<float> caption [[texture(0)]]) {
        float2 p = in.local - float2(0, 24);
        float h = u.view.y - 48.0;
        float2 q = abs(p - float2(u.view.x, h) * 0.5) - float2((u.view.x - h) * 0.5, 0);
        float distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - h * 0.5;
        float4 state = births[0];
        float ragged = (noise(float2(p.y * 0.32, state.y * 9.0)) - 0.5) * 9.0 + (noise(p * 1.8 + state.y * 15.0) - 0.5) * 3.0;
        float edge = state.x + ragged * (1.0 - state.w) * smoothstep(0.0, 0.03, state.z);
        float mask = state.z == 0 ? 1.0 : smoothstep(-0.7, 0.7, p.x - edge);
        uint column = uint(clamp(p.x / u.view.x * 120.0, 0.0, 119.0));
        float4 restoration = births[122 + column];
        float arrival = state.y - restoration.x - hash(floor(p.y * 0.5) + float(column)) * 0.045;
        if (restoration.y > 0.0 && state.w == 0.0) mask *= smoothstep(0.20, 0.32, arrival);
        float alpha = (1.0 - smoothstep(-0.5, 0.5, distance)) * mask;
        float4 result = float4(u.color.rgb * alpha, alpha);
        float2 uv = (p - u.caption.xy) / max(u.caption.zw, float2(1));
        if (all(uv >= 0.0) && all(uv <= 1.0)) {
            constexpr sampler sampling(filter::linear);
            float phase = fract(u.view.w / 1.6);
            float low = 0.0, high = 1.0;
            for (uint i = 0; i < 10; i++) {
                float t = (low + high) * 0.5;
                float x = 3.0 * (1.0 - t) * t * t * 0.58 + 3.0 * (1.0 - t) * (1.0 - t) * t * 0.42 + t * t * t;
                if (x < phase) low = t; else high = t;
            }
            float t = (low + high) * 0.5;
            float eased = t * t * (3.0 - 2.0 * t);
            float center = mix(-0.3, 1.3, eased);
            float shimmer = state.w > 0.0 ? 1.0 : mix(0.35, 1.0, max(0.0, 1.0 - abs(uv.x - center) / 0.3));
            float4 text = caption.sample(sampling, float2(uv.x, 1.0 - uv.y)) * mask * shimmer;
            result = text + result * (1.0 - text.a);
        }
        return result;
    }
    vertex Sprite dustVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &u [[buffer(0)]], constant float4 *births [[buffer(1)]]) {
        bool restoring = iid >= 7680;
        uint column = restoring ? (iid - 7680) / 32 : 0;
        float4 restoration = births[122 + column];
        float4 birth = restoring ? float4((float(column) + 0.5) * u.track.z / 120.0, restoration.x, 0.5, restoration.y) : births[1 + iid / 64];
        float age = births[0].y - birth.y;
        float r = hash(float(iid) + birth.y * 11.0);
        float seed = r * 60.0;
        float strength = 1.0 + birth.z * 2.0;
        float life = 0.65 + r * 0.85;
        float2 origin = float2(u.track.x + birth.x - 4.0 + hash(seed + 2.0) * 8.0, u.track.y + hash(seed + 3.0) * u.track.w);
        float2 curl = float2(sin(age * 7.0 + seed), cos(age * 5.0 + seed)) * age * 5.0 * strength;
        float2 motion = float2((r - 0.5) * 24.0 * age, (12.0 + r * 16.0) * age + 12.0 * age * age) + curl;
        float restoreFade = 1.0;
        if (restoring) {
            float2 target = u.track.xy + float2(birth.x + (hash(seed + 8.0) - 0.5) * u.track.z / 120.0, hash(seed + 3.0) * u.track.w);
            float stagger = hash(floor((target.y - u.track.y) * 0.5) + float(column)) * 0.045;
            float t = max(0.0, age - stagger);
            float response = exp(-t * 16.0) * (cos(t * 18.0) + 0.35 * sin(t * 18.0));
            float2 displacement = float2((r - 0.5) * 38.0, 18.0 + hash(seed + 4.0) * 35.0);
            motion = target + displacement * response - origin;
            restoreFade = (1.0 - smoothstep(0.20, 0.32, t)) * step(0.0, age) * (1.0 - births[0].w);
        }
        float2 corner = float2(vid & 1, (vid >> 1) & 1) * 2.0 - 1.0;
        float radius = (0.22 + r * 0.48) * (0.85 + 0.15 * sin(age * 19.0 + seed));
        float2 point = origin + motion + corner * radius;
        Sprite out;
        out.position = float4(point / u.view.xy * 2.0 - 1.0, 0, 1);
        out.local = corner;
        float boundaryFade = smoothstep(4.0, 20.0, point.x) * smoothstep(4.0, 20.0, u.view.x - point.x) * smoothstep(4.0, 28.0, point.y) * smoothstep(8.0, 40.0, u.view.y - point.y);
        out.alpha = restoreFade * boundaryFade * birth.w * (1.0 - births[0].w) * step(float(iid % 64), 23.0 + birth.z * 40.0) * (1.0 - smoothstep(0.15, life, age)) * (0.55 + 0.45 * sin(age * 23.0 + seed) * sin(age * 23.0 + seed));
        out.shade = 0.55 + r * 0.35;
        return out;
    }
    fragment float4 dustFragment(Sprite in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float alpha = in.alpha * (1.0 - smoothstep(0.4, 1.0, length(in.local)));
        float gray = mix(u.color.r, u.color.r > 0.5 ? 0.52 : 0.8, in.shade);
        return float4(float3(gray) * alpha, alpha);
    }
    """

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            return nil
        }
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.source, options: nil)
        } catch {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "dustVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "dustFragment")
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        descriptor.vertexFunction = library.makeFunction(name: "trackVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "trackFragment")
        guard let trackPipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.trackPipeline = trackPipeline
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        captionTexture = device.makeTexture(descriptor: textureDescriptor)
        var clear: UInt32 = 0
        captionTexture?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &clear, bytesPerRow: 4)
    }

    func snapshot(_ source: MTLTexture) -> CGImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat, width: source.width, height: source.height, mipmapped: false)
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor), let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: source.width, height: source.height, depth: 1), to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        let row = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: row * texture.height)
        bytes.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0) }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func prepareCaption(_ label: NSAttributedString, rect: CGRect, scale: CGFloat) {
        let width = max(1, Int(ceil(rect.width * scale)))
        let height = max(1, Int(ceil(rect.height * scale)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let bytes = context.data else { return }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        label.draw(in: CGRect(origin: .zero, size: rect.size))
        NSGraphicsContext.restoreGraphicsState()
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        captionTexture = texture
        captionRect = rect
    }

    func encode(_ frame: UnsafeBufferPointer<SIMD4<Float>>, size: CGSize, scale: CGFloat, background: NSColor, texture: MTLTexture, command: MTLCommandBuffer, canvasSize: CGSize? = nil, trackOrigin: CGPoint = CGPoint(x: 0, y: ConfirmationParticles.overflow), drawsTrack: Bool = true, drawsAsh: Bool = true) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let bytes = frame.baseAddress, !frame.isEmpty {
            let rgb = background.usingColorSpace(.sRGB)!
            let canvas = canvasSize ?? CGSize(width: size.width, height: size.height + ConfirmationParticles.overflow * 2)
            let tint = confirmationThumbColor(progress: 1).usingColorSpace(.sRGB)!
            var uniforms = (SIMD4<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1), SIMD4(Float(canvas.width), Float(canvas.height), Float(scale), Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1.6))), SIMD4(Float(captionRect.minX), Float(captionRect.minY), Float(captionRect.width), Float(captionRect.height)), SIMD4(Float(trackOrigin.x), Float(trackOrigin.y), Float(size.width), Float(size.height)), SIMD4<Float>(Float(tint.redComponent), Float(tint.greenComponent), Float(tint.blueComponent), 0))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SIMD4<Float>>.stride * 5, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SIMD4<Float>>.stride * 5, index: 0)
            encoder.setVertexBytes(bytes, length: frame.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.setFragmentBytes(bytes, length: frame.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.setFragmentTexture(captionTexture, index: 0)
            if drawsTrack {
                encoder.setRenderPipelineState(trackPipeline)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            if drawsAsh {
                encoder.setRenderPipelineState(pipeline)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 120 * 64 + 120 * 32)
            }
        }
        encoder.endEncoding()
    }
}

