import Cocoa
import Metal
import MetalKit
import QuartzCore
import simd

enum Variant: Int, CaseIterable {
    case baseline
    case planet
    case particles
    case liquid
    case dissolve
    case ghost
    case mosaic
    case globe
    case flow
    case pieces

    var title: String {
        switch self {
        case .baseline: return "Today"
        case .planet: return "Planet"
        case .particles: return "Particles"
        case .liquid: return "Liquid"
        case .dissolve: return "Dissolve"
        case .ghost: return "Ghost"
        case .mosaic: return "Mosaic"
        case .globe: return "Globe"
        case .flow: return "Flow"
        case .pieces: return "Pieces"
        }
    }
}

struct Avatar {
    let name: String
    let image: CGImage
}

enum Avatars {
    static let size = 256

    static func context() -> CGContext {
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    static func gradient(_ context: CGContext, _ colors: [NSColor], from: CGPoint, to: CGPoint) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map(\.cgColor) as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    static func sparkle(_ context: CGContext, center: CGPoint, radius: CGFloat) {
        let path = CGMutablePath()
        let inner = radius * 0.22
        for index in 0 ..< 8 {
            let angle = CGFloat(index) * .pi / 4 - .pi / 2
            let distance = index % 2 == 0 ? radius : inner
            let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        context.addPath(path)
        context.fillPath()
    }

    static var assistant: Avatar {
        let context = context()
        let full = CGFloat(size)
        gradient(context, [NSColor(srgbRed: 0.42, green: 0.36, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.86, green: 0.36, blue: 0.78, alpha: 1), NSColor(srgbRed: 0.98, green: 0.62, blue: 0.45, alpha: 1)], from: CGPoint(x: 0, y: 0), to: CGPoint(x: full, y: full))
        context.setFillColor(NSColor.white.cgColor)
        sparkle(context, center: CGPoint(x: full * 0.56, y: full * 0.56), radius: full * 0.3)
        sparkle(context, center: CGPoint(x: full * 0.3, y: full * 0.3), radius: full * 0.12)
        return Avatar(name: "Assistant", image: context.makeImage()!)
    }

    static var initials: Avatar {
        let context = context()
        let full = CGFloat(size)
        gradient(context, [NSColor(srgbRed: 0.33, green: 0.71, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.16, green: 0.45, blue: 0.86, alpha: 1)], from: CGPoint(x: 0, y: 0), to: CGPoint(x: 0, y: full))
        let text = NSAttributedString(string: "AK", attributes: [.font: NSFont.systemFont(ofSize: full * 0.4, weight: .semibold), .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.saveGState()
        context.translateBy(x: (full - bounds.width) / 2 - bounds.minX, y: (full + bounds.height) / 2 + bounds.minY)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
        return Avatar(name: "Initials", image: context.makeImage()!)
    }

    static var scene: Avatar {
        let context = context()
        let full = CGFloat(size)
        gradient(context, [NSColor(srgbRed: 0.98, green: 0.66, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.93, green: 0.36, blue: 0.42, alpha: 1), NSColor(srgbRed: 0.33, green: 0.2, blue: 0.48, alpha: 1)], from: CGPoint(x: 0, y: full), to: CGPoint(x: 0, y: 0))
        context.setFillColor(NSColor(srgbRed: 1, green: 0.9, blue: 0.62, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: full * 0.56, y: full * 0.22, width: full * 0.24, height: full * 0.24))
        for (index, color) in [NSColor(srgbRed: 0.24, green: 0.16, blue: 0.4, alpha: 1), NSColor(srgbRed: 0.12, green: 0.1, blue: 0.26, alpha: 1)].enumerated() {
            let path = CGMutablePath()
            let base = full * (0.62 + CGFloat(index) * 0.12)
            path.move(to: CGPoint(x: 0, y: full))
            path.addLine(to: CGPoint(x: 0, y: base))
            for step in 0 ... 16 {
                let x = full * CGFloat(step) / 16
                path.addLine(to: CGPoint(x: x, y: base - sin(CGFloat(step) * 0.7 + CGFloat(index) * 2) * full * 0.06))
            }
            path.addLine(to: CGPoint(x: full, y: full))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
        return Avatar(name: "Photo", image: context.makeImage()!)
    }

    static func load(_ path: String) -> Avatar? {
        guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let context = context()
        let full = CGFloat(size)
        let side = CGFloat(min(image.width, image.height))
        let crop = image.cropping(to: CGRect(x: (CGFloat(image.width) - side) / 2, y: (CGFloat(image.height) - side) / 2, width: side, height: side)) ?? image
        context.saveGState()
        context.translateBy(x: 0, y: full)
        context.scaleBy(x: 1, y: -1)
        context.draw(crop, in: CGRect(x: 0, y: 0, width: full, height: full))
        context.restoreGState()
        return Avatar(name: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, image: context.makeImage()!)
    }
}

final class LabRenderer {
    struct Uniforms {
        var center: SIMD2<Float>
        var radius: Float
        var scale: Float
        var time: Float
        var mode: Int32
        var particleCount: Int32
        var segmentCount: Int32
        var core: SIMD4<Float>
        var pieceCount: Int32
    }

    static let shared = LabRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var textures: [String: MTLTexture] = [:]

    private init() {
        device = ChatNeuralRenderer.shared!.device
        queue = ChatNeuralRenderer.shared!.queue
        let library = try! device.makeLibrary(source: LabRenderer.source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "labVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "labFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = false
        pipeline = try! device.makeRenderPipelineState(descriptor: descriptor)
    }

    func texture(_ avatar: Avatar) -> MTLTexture {
        if let cached = textures[avatar.name] {
            return cached
        }
        let texture = try! MTKTextureLoader(device: device).newTexture(cgImage: avatar.image, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft])
        textures[avatar.name] = texture
        return texture
    }

    func encode(variant: Variant, avatar: Avatar, frame: ChatNeuralFrame, pieces: [SIMD4<Float>] = [], pieceInfo: [SIMD4<Float>] = [], size: NSSize, scale: CGFloat, into target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        if variant == .baseline {
            ChatNeuralRenderer.shared!.encode(frame, color: .white, scale: scale, into: target, commandBuffer: commandBuffer)
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        var uniforms = Uniforms(center: SIMD2(Float(size.width / 2), Float(size.height / 2)), radius: Float(min(size.width, size.height)) * 0.36, scale: Float(scale), time: frame.time, mode: Int32(variant.rawValue), particleCount: Int32(frame.particles.count), segmentCount: Int32(frame.segments.count), core: frame.core, pieceCount: Int32(pieces.count))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        let empty = [SIMD4<Float>(0, 0, 0, 0)]
        for (index, items) in [frame.particles, frame.segments, frame.segmentInfo, pieces, pieceInfo].enumerated() {
            let values = items.isEmpty ? empty : items
            values.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: index + 1) }
        }
        encoder.setFragmentTexture(texture(avatar), index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 center;
        float radius;
        float scale;
        float time;
        int mode;
        int particleCount;
        int segmentCount;
        float4 core;
        int pieceCount;
    };

    float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float noise2(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 w = f * f * (3.0 - 2.0 * f);
        float a = hash21(i), b = hash21(i + float2(1, 0)), c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
        return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
    }

    float fbm(float2 p) {
        float value = 0.0;
        float amplitude = 0.5;
        for (int i = 0; i < 5; i++) {
            value += amplitude * noise2(p);
            p = p * 2.03 + float2(17.1, 9.7);
            amplitude *= 0.5;
        }
        return value;
    }

    struct Out {
        float4 position [[position]];
    };

    vertex Out labVertex(uint id [[vertex_id]]) {
        float2 corners[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
        Out out;
        out.position = float4(corners[id], 0, 1);
        return out;
    }

    fragment float4 labFragment(Out in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *particles [[buffer(1)]], constant float4 *segments [[buffer(2)]], constant float4 *info [[buffer(3)]], constant float4 *pieces [[buffer(4)]], constant float4 *pieceInfo [[buffer(5)]], texture2d<float> avatar [[texture(0)]]) {
        constexpr sampler pixels(coord::normalized, filter::linear, address::mirrored_repeat);
        float2 p = in.position.xy / u.scale;
        float px = 1.0 / u.scale;
        float light = 0.0;
        float2 toCore = p - u.core.xy;
        light += u.core.w * exp(-dot(toCore, toCore) / max(u.core.z * u.core.z, 1e-4));
        for (int i = 0; i < u.particleCount; i++) {
            float4 item = particles[i];
            float d = length(p - item.xy);
            float r = item.z;
            float body = 1.0 - smoothstep(r - px * 0.6, r + px * 0.6, d);
            float halo = exp(-(d * d) / (r * r * 2.5)) * 0.3;
            light += item.w * (body + halo);
        }
        float bolts = 0.0;
        for (int i = 0; i < u.segmentCount; i++) {
            float4 s = segments[i];
            float4 k = info[i];
            float2 ab = s.zw - s.xy;
            float t = clamp(dot(p - s.xy, ab) / max(dot(ab, ab), 1e-5), 0.0, 1.0);
            float d = length(p - (s.xy + ab * t));
            float hot = 1.0 - smoothstep(k.y - px * 0.6, k.y + px * 0.6, d);
            float glow = exp(-(d * d) / (k.z * k.z));
            bolts += k.x * (hot * 1.6 + glow * 0.55);
        }
        float neural = 1.0 - exp(-(light + bolts) * 1.05);
        float spark = 1.0 - exp(-bolts * 1.4);

        float2 n = (p - u.center) / u.radius;
        float len = length(n);
        float clip = 1.0 - smoothstep(1.0 - px / u.radius, 1.0 + px / u.radius, len);
        float z = sqrt(max(0.0, 1.0 - len * len));
        float angle = u.time * 0.5;
        float x2 = n.x * cos(angle) + z * sin(angle);
        float z2 = -n.x * sin(angle) + z * cos(angle);
        float2 planetUV = float2(x2, n.y) * 0.5 + 0.5;
        float3 normal = float3(n, z);
        float diffuse = 0.58 + 0.42 * max(0.0, dot(normal, normalize(float3(-0.45, -0.55, 0.7))));
        float2 shine = n - float2(-0.38, -0.42);
        float highlight = exp(-dot(shine, shine) / 0.035) * 0.45;
        float rim = pow(1.0 - z, 3.0);
        float back = smoothstep(0.15, -0.15, z2);

        float3 color = float3(0.0);
        float alpha = 0.0;
        if (u.mode == 1) {
            float3 base = avatar.sample(pixels, planetUV).rgb;
            base = mix(base, base * 0.55, back * 0.6) * diffuse + highlight;
            base = mix(base, base * 0.45, rim * 0.7);
            color = base * (1.0 - neural * 0.5) + float3(1.0) * (neural * 0.55 + spark * 0.6);
            alpha = clip;
            color *= clip;
        } else if (u.mode == 2) {
            float2 uv = n * 0.5 + 0.5;
            float3 base = avatar.sample(pixels, uv + float2(sin(u.time * 0.7), cos(u.time * 0.5)) * 0.04).rgb;
            float3 tint = min(float3(1.0), base * 1.5 + 0.12);
            alpha = 1.0 - exp(-(light + bolts) * 2.6);
            color = tint * alpha + float3(1.0) * spark * 0.5;
        } else if (u.mode == 3) {
            float2 q = n * (1.0 - 0.2 * len * len);
            float2 w = float2(fbm(q * 2.2 + float2(u.time * 0.35, 0.0)), fbm(q * 2.2 + float2(7.3, -u.time * 0.3))) - 0.5;
            float2 uv = (q + w * 0.42) * 0.5 + 0.5;
            float3 base = avatar.sample(pixels, uv).rgb * (0.8 + 0.2 * diffuse) + highlight * 0.6;
            base = mix(base, base * 0.5, rim * 0.6);
            color = base * (1.0 - neural * 0.45) + float3(1.0) * (neural * 0.5 + spark * 0.6);
            alpha = clip;
            color *= clip;
        } else if (u.mode == 5) {
            float3 ghost = avatar.sample(pixels, planetUV).rgb * diffuse + highlight * 0.5;
            ghost = mix(ghost, ghost * 0.4, rim * 0.8);
            float ghostLum = dot(avatar.sample(pixels, planetUV).rgb, float3(0.299, 0.587, 0.114));
            float ghostAlpha = clip * (0.3 + 0.55 * smoothstep(0.55, 0.95, ghostLum));
            float lit = 1.0 - exp(-(light + bolts) * 2.6);
            float3 tint = min(float3(1.0), avatar.sample(pixels, planetUV).rgb * 1.55 + 0.15);
            float bloom = (1.0 - exp(-light * 0.6)) * clip;
            color = ghost * ghostAlpha * (1.0 - lit) + ghost * bloom * 0.6 + tint * lit + float3(1.0) * spark * 0.55;
            alpha = max(ghostAlpha, lit);
        } else if (u.mode == 6) {
            float cell = u.radius / 15.0;
            float2 g = (p - u.center) / cell;
            float row = floor(g.y);
            float shift = fmod(abs(row), 2.0) * 0.5;
            float2 dotCell = float2(floor(g.x - shift) + 0.5 + shift, row + 0.5);
            float2 dotPos = u.center + dotCell * cell;
            float2 dn = (dotPos - u.center) / u.radius;
            float dl = length(dn);
            float dz = sqrt(max(0.0, 1.0 - dl * dl));
            float dx2 = dn.x * cos(angle) + dz * sin(angle);
            float3 sample = avatar.sample(pixels, float2(dx2, dn.y) * 0.5 + 0.5).rgb;
            float lum = dot(sample, float3(0.299, 0.587, 0.114));
            float inside = 1.0 - smoothstep(0.92, 1.0, dl);
            float near = 1.0 - exp(-(light + bolts) * 1.8);
            float radius = cell * (0.2 + 0.16 * lum + 0.14 * near) * (0.75 + 0.25 * dz);
            float speck = (1.0 - smoothstep(radius - px * 0.7, radius + px * 0.7, length(p - dotPos))) * inside;
            float bright = 0.5 + 0.45 * smoothstep(0.55, 0.95, lum) + 1.0 * near;
            float3 tint = min(float3(1.0), sample * bright + near * 0.12);
            float lit = 1.0 - exp(-(light + bolts) * 2.2);
            color = tint * speck + float3(1.0) * (spark * 0.6 + lit * 0.15) * (1.0 - speck);
            alpha = max(speck, max(spark * 0.6, lit * 0.15));
        } else if (u.mode == 7) {
            float tilt = 0.38;
            float spin = u.time * 0.32;
            float3 w = float3(n.x, n.y * cos(tilt) - z * sin(tilt), n.y * sin(tilt) + z * cos(tilt));
            w = float3(w.x * cos(spin) + w.z * sin(spin), w.y, -w.x * sin(spin) + w.z * cos(spin));
            float rows = 25.0;
            float lat = asin(clamp(w.y, -1.0, 1.0));
            float lon = atan2(w.x, w.z);
            float spacing = M_PI_F / rows;
            float best = 10.0;
            for (int k = -1; k <= 1; k++) {
                float band = clamp(round(lat / spacing) + float(k), -floor(rows * 0.5), floor(rows * 0.5));
                float latC = band * spacing;
                float count = max(1.0, round(2.0 * rows * cos(latC)));
                float step = 2.0 * M_PI_F / count;
                float lonC = round(lon / step) * step + (fmod(abs(band), 2.0) * 0.5) * step * 0.0;
                float3 d = float3(cos(latC) * sin(lonC), sin(latC), cos(latC) * cos(lonC));
                best = min(best, length(w - d));
            }
            float3 sample = avatar.sample(pixels, n * 0.5 + 0.5).rgb;
            float lum = dot(sample, float3(0.299, 0.587, 0.114));
            float near = 1.0 - exp(-(light + bolts) * 1.6);
            float facing = smoothstep(0.0, 0.35, z);
            float radius = spacing * (0.12 + 0.3 * sqrt(lum) + 0.08 * near);
            float aa = px / u.radius * 1.2;
            float speck = (1.0 - smoothstep(radius - aa, radius + aa, best)) * clip;
            float bright = (0.55 + 0.35 * smoothstep(0.5, 0.95, lum) + 1.1 * near) * (0.55 + 0.45 * facing);
            float3 tint = min(float3(1.0), sample * bright + near * 0.15);
            float halo = clip * exp(-best * best / (spacing * spacing * 0.5)) * near * 0.35;
            float under = clip * 0.13 * (0.6 + 0.4 * facing);
            float3 base = sample * under;
            color = tint * speck + (base + sample * halo) * (1.0 - speck) + float3(1.0) * spark * 0.6 * (1.0 - speck);
            alpha = max(speck, max(under + halo, spark * 0.6));
        } else if (u.mode == 8) {
            float3 sample = avatar.sample(pixels, n * 0.5 + 0.5).rgb;
            float lum = dot(sample, float3(0.299, 0.587, 0.114));
            float near = 1.0 - exp(-(light + bolts) * 1.6);

            float cell = u.radius / 15.0;
            float2 g = (p - u.center) / cell;
            float row = floor(g.y);
            float shift = fmod(abs(row), 2.0) * 0.5;
            float2 tile = float2(floor(g.x - shift) + 0.5 + shift, row + 0.5);
            float2 tilePos = u.center + tile * cell;
            float2 tn = (tilePos - u.center) / u.radius;
            float flowing = smoothstep(0.52, 0.68, fbm(tn * 1.7 + float2(u.time * 0.22, -u.time * 0.17)));
            float3 tileColor = avatar.sample(pixels, tn * 0.5 + 0.5).rgb;
            float tileLum = dot(tileColor, float3(0.299, 0.587, 0.114));
            float tz = sqrt(max(0.0, 1.0 - dot(tn, tn)));
            float tileRadius = cell * (0.2 + 0.2 * sqrt(tileLum) + 0.1 * near) * (0.7 + 0.3 * tz) * (1.0 - flowing);
            float flat = (1.0 - smoothstep(tileRadius - px * 0.7, tileRadius + px * 0.7, length(p - tilePos))) * (1.0 - smoothstep(0.93, 1.0, length(tn)));

            float tilt = 0.38;
            float spin = u.time * 0.45;
            float3 w = float3(n.x, n.y * cos(tilt) - z * sin(tilt), n.y * sin(tilt) + z * cos(tilt));
            w = float3(w.x * cos(spin) + w.z * sin(spin), w.y, -w.x * sin(spin) + w.z * cos(spin));
            float rows = 30.0;
            float lat = asin(clamp(w.y, -1.0, 1.0));
            float lon = atan2(w.x, w.z);
            float spacing = M_PI_F / rows;
            float best = 10.0;
            for (int k = -1; k <= 1; k++) {
                float band = clamp(round(lat / spacing) + float(k), -floor(rows * 0.5), floor(rows * 0.5));
                float latC = band * spacing;
                float count = max(1.0, round(2.0 * rows * cos(latC)));
                float step = 2.0 * M_PI_F / count;
                float lonC = round(lon / step) * step;
                float3 d = float3(cos(latC) * sin(lonC), sin(latC), cos(latC) * cos(lonC));
                best = min(best, length(w - d));
            }
            float here = smoothstep(0.52, 0.68, fbm(n * 1.7 + float2(u.time * 0.22, -u.time * 0.17)));
            float orbitRadius = spacing * (0.14 + 0.26 * sqrt(lum) + 0.08 * near) * here;
            float aa = px / u.radius * 1.2;
            float orbit = (1.0 - smoothstep(orbitRadius - aa, orbitRadius + aa, best)) * clip * smoothstep(0.0, 0.3, z);

            float bright = 0.55 + 0.4 * smoothstep(0.5, 0.95, lum) + 1.0 * near;
            float3 flatTint = min(float3(1.0), tileColor * (0.55 + 0.4 * smoothstep(0.5, 0.95, tileLum) + 1.0 * near));
            float3 orbitTint = min(float3(1.0), sample * bright * (0.75 + 0.25 * z) + 0.06);
            float speck = max(flat, orbit);
            color = flatTint * flat + orbitTint * orbit * (1.0 - flat) + float3(1.0) * spark * 0.6 * (1.0 - speck);
            alpha = max(speck, spark * 0.6);
        } else if (u.mode == 9) {
            float cell = u.radius / 15.0;
            float2 g = (p - u.center) / cell;
            float row = floor(g.y);
            float shift = fmod(abs(row), 2.0) * 0.5;
            float2 tile = float2(floor(g.x - shift) + 0.5 + shift, row + 0.5);
            float2 tilePos = u.center + tile * cell;
            float2 tn = (tilePos - u.center) / u.radius;
            float3 tileColor = avatar.sample(pixels, tn * 0.5 + 0.5).rgb;
            float tileLum = dot(tileColor, float3(0.299, 0.587, 0.114));
            float tz = sqrt(max(0.0, 1.0 - dot(tn, tn)));
            float vacancy = 0.0;
            float flyBody = 0.0;
            float3 flyColor = float3(0.0);
            float glow = 0.0;
            float3 glowColor = float3(0.0);
            for (int i = 0; i < u.pieceCount; i++) {
                float4 piece = pieces[i];
                float lift = pieceInfo[i].x;
                if (length(piece.zw - tilePos) < cell * 0.3) {
                    vacancy = max(vacancy, smoothstep(0.0, 0.25, lift));
                }
                if (lift < 0.01) {
                    continue;
                }
                float2 home = (piece.zw - u.center) / u.radius;
                float3 c = avatar.sample(pixels, home * 0.5 + 0.5).rgb;
                float l = dot(c, float3(0.299, 0.587, 0.114));
                float r = cell * (0.22 + 0.2 * sqrt(l)) * (1.0 + 0.4 * lift);
                float d = length(p - piece.xy);
                float b = (1.0 - smoothstep(r - px * 0.7, r + px * 0.7, d)) * smoothstep(0.0, 0.2, lift);
                if (b > flyBody) {
                    flyBody = b;
                    flyColor = c;
                }
                float h = exp(-(d * d) / (r * r * 6.0)) * 0.3 * lift * pieceInfo[i].z;
                glow += h;
                glowColor += c * h;
            }
            float inside = 1.0 - smoothstep(0.92, 1.0, length(tn));
            float tileRadius = cell * (0.2 + 0.2 * sqrt(tileLum)) * (0.7 + 0.3 * tz) * (1.0 - vacancy);
            float flat = (1.0 - smoothstep(tileRadius - px * 0.7, tileRadius + px * 0.7, length(p - tilePos))) * inside;
            float3 flatTint = min(float3(1.0), tileColor * (0.5 + 0.45 * smoothstep(0.5, 0.95, tileLum)));
            float3 flyTint = min(float3(1.0), flyColor * 1.25 + 0.1);
            float3 halo = glow > 0.0 ? min(float3(1.0), glowColor / glow * 1.3) * min(glow, 1.0) : float3(0.0);
            float speck = max(flat, flyBody);
            color = flatTint * flat * (1.0 - flyBody) + flyTint * flyBody + halo * (1.0 - speck) + float3(1.0) * spark * 0.55 * (1.0 - speck);
            alpha = max(speck, max(min(glow, 1.0), spark * 0.55));
        } else {
            float threshold = 0.4 + 0.14 * sin(u.time * 0.9);
            float grain = fbm(n * 2.6 + float2(u.time * 0.12, -u.time * 0.1));
            float visible = smoothstep(threshold - 0.035, threshold + 0.035, grain) * clip;
            float edge = (1.0 - smoothstep(0.0, 0.06, abs(grain - threshold))) * clip;
            float3 base = avatar.sample(pixels, planetUV).rgb * diffuse + highlight;
            float3 dust = min(float3(1.0), avatar.sample(pixels, n * 0.5 + 0.5).rgb * 1.35 + 0.08);
            float dustAlpha = (1.0 - exp(-(light + bolts) * 2.6)) * (1.0 - visible);
            color = base * visible + dust * dustAlpha + float3(1.0) * (edge * 0.7 + spark * 0.5);
            alpha = max(visible, max(dustAlpha, edge * 0.7));
        }
        alpha = clamp(alpha, 0.0, 1.0);
        return float4(min(color, float3(alpha)), alpha);
    }
    """
}

final class SphereCell {
    let variant: Variant
    let avatar: Avatar
    private var cloud: ChatNeuralCloud
    private let seed: UInt64
    private var homes: [SIMD2<Float>] = []
    private var homesSize: NSSize = .zero

    init(variant: Variant, avatar: Avatar, seed: UInt64) {
        self.variant = variant
        self.avatar = avatar
        self.cloud = ChatNeuralCloud(seed: seed)
        self.seed = seed
    }

    func pieces(_ frame: ChatNeuralFrame, time: Double, size: NSSize) -> (pieces: [SIMD4<Float>], info: [SIMD4<Float>]) {
        guard variant == .pieces, !frame.particles.isEmpty else {
            return ([], [])
        }
        if homesSize != size {
            homesSize = size
            let radius = Float(min(size.width, size.height)) * 0.36
            let cell = radius / 15
            let center = SIMD2(Float(size.width / 2), Float(size.height / 2))
            var tiles: [SIMD2<Float>] = []
            for row in -16 ... 16 {
                let shift: Float = abs(row) % 2 == 1 ? 0.5 : 0
                for column in -17 ... 17 {
                    let local = SIMD2(Float(column) + 0.5 + shift, Float(row) + 0.5) * cell
                    if simd_length(local) < radius * 0.9 {
                        tiles.append(center + local)
                    }
                }
            }
            var generator = LabRandom(seed: seed)
            tiles.shuffle(using: &generator)
            homes = tiles
        }
        var pieces: [SIMD4<Float>] = []
        var info: [SIMD4<Float>] = []
        for (index, particle) in frame.particles.enumerated() where !homes.isEmpty {
            let home = homes[index % homes.count]
            let phase = Float(index) * 0.618
            let cycle = (Float(time) * 0.12 + phase).truncatingRemainder(dividingBy: 1)
            func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
                let t = min(max((x - a) / (b - a), 0), 1)
                return t * t * (3 - 2 * t)
            }
            let lift = smooth(0.06, 0.2, cycle) * (1 - smooth(0.42, 0.56, cycle))
            let current = home + (SIMD2(particle.x, particle.y) - home) * lift
            pieces.append(SIMD4(current.x, current.y, home.x, home.y))
            info.append(SIMD4(lift, particle.z, min(1, particle.w * 1.4 + 0.3), 0))
        }
        return (pieces, info)
    }

    func frame(time: Double, size: NSSize) -> ChatNeuralFrame {
        cloud.step(to: time)
        return cloud.frame(time: time, size: size)
    }
}

struct LabRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E3779B97F4A7C15 | 1
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

final class SphereView: NSView {
    let cell: SphereCell
    private let metal = CAMetalLayer()

    init(frame: NSRect, cell: SphereCell) {
        self.cell = cell
        super.init(frame: frame)
        metal.device = LabRenderer.shared.device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.framebufferOnly = true
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        return metal
    }

    override var isFlipped: Bool {
        return true
    }

    func render(time: Double) {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard let drawable = metal.nextDrawable(), let buffer = LabRenderer.shared.queue.makeCommandBuffer() else {
            return
        }
        let frame = cell.frame(time: time, size: bounds.size)
        let pieces = cell.pieces(frame, time: time, size: bounds.size)
        LabRenderer.shared.encode(variant: cell.variant, avatar: cell.avatar, frame: frame, pieces: pieces.pieces, pieceInfo: pieces.info, size: bounds.size, scale: scale, into: drawable.texture, commandBuffer: buffer)
        buffer.present(drawable)
        buffer.commit()
    }
}

enum Layout {
    static let cell: CGFloat = 132
    static let bubble: CGFloat = 52
    static let header: CGFloat = 34
    static let side: CGFloat = 96
    static let wanted: [Variant] = [.baseline, .mosaic, .pieces, .globe, .ghost]
}

func label(_ text: String, frame: NSRect, size: CGFloat = 12, alignment: NSTextAlignment = .center) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.frame = frame
    field.alignment = alignment
    field.textColor = NSColor(white: 0.78, alpha: 1)
    field.font = .systemFont(ofSize: size, weight: .medium)
    return field
}

func snapshot(avatars: [Avatar], times: [Double], path: String) {
    let scale: CGFloat = 2
    let variants = Layout.wanted
    let size = NSSize(width: Layout.cell, height: Layout.cell)
    let columns = variants.count
    let rows = avatars.count * times.count
    let width = Int((Layout.side + CGFloat(columns) * Layout.cell) * scale)
    let height = Int((Layout.header + CGFloat(rows) * Layout.cell) * scale)
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.setFillColor(NSColor(srgbRed: 0.11, green: 0.13, blue: 0.16, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let renderer = LabRenderer.shared
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .managed
    func text(_ string: String, at point: CGPoint) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 12 * scale, weight: .medium), .foregroundColor: NSColor(white: 0.8, alpha: 1)]))
        context.textPosition = point
        CTLineDraw(line, context)
    }
    for (column, variant) in variants.enumerated() {
        text(variant.title, at: CGPoint(x: (Layout.side + CGFloat(column) * Layout.cell + 12) * scale, y: CGFloat(height) - 22 * scale))
    }
    for (avatarIndex, avatar) in avatars.enumerated() {
        for (timeIndex, time) in times.enumerated() {
            let row = avatarIndex * times.count + timeIndex
            let top = CGFloat(height) - (Layout.header + CGFloat(row + 1) * Layout.cell) * scale
            text("\(avatar.name) \(String(format: "%.1fs", time))", at: CGPoint(x: 8 * scale, y: top + Layout.cell * scale / 2))
            for (column, variant) in variants.enumerated() {
                let cell = SphereCell(variant: variant, avatar: avatar, seed: UInt64(17 + avatarIndex))
                var frame = ChatNeuralFrame()
                var clock = 0.0
                while clock < time {
                    clock = min(time, clock + 1.0 / 60)
                    frame = cell.frame(time: clock, size: size)
                }
                let target = renderer.device.makeTexture(descriptor: descriptor)!
                let buffer = renderer.queue.makeCommandBuffer()!
                let pieces = cell.pieces(frame, time: time, size: size)
                renderer.encode(variant: variant, avatar: avatar, frame: frame, pieces: pieces.pieces, pieceInfo: pieces.info, size: size, scale: scale, into: target, commandBuffer: buffer)
                let blit = buffer.makeBlitCommandEncoder()!
                blit.synchronize(resource: target)
                blit.endEncoding()
                buffer.commit()
                buffer.waitUntilCompleted()
                var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
                target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
                let provider = CGDataProvider(data: Data(bytes) as CFData)!
                let image = CGImage(width: target.width, height: target.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: target.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
                context.draw(image, in: CGRect(x: (Layout.side + CGFloat(column) * Layout.cell) * scale, y: top, width: Layout.cell * scale, height: Layout.cell * scale))
            }
        }
    }
    let url = URL(fileURLWithPath: path)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    print("saved \(path)")
}

final class LabWindow: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var views: [SphereView] = []
    private var timer: Timer?
    private let started = CACurrentMediaTime()
    private let avatars: [Avatar]

    init(avatars: [Avatar]) {
        self.avatars = avatars
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let variants = Layout.wanted
        let width = Layout.side + CGFloat(variants.count) * Layout.cell
        let height = Layout.header + CGFloat(avatars.count) * Layout.cell + Layout.header + Layout.bubble + 24
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Neural sphere lab"
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.13, blue: 0.16, alpha: 1).cgColor
        window.contentView = content
        for (column, variant) in variants.enumerated() {
            content.addSubview(label(variant.title, frame: NSRect(x: Layout.side + CGFloat(column) * Layout.cell, y: 10, width: Layout.cell, height: 18)))
        }
        for (row, avatar) in avatars.enumerated() {
            let top = Layout.header + CGFloat(row) * Layout.cell
            content.addSubview(label(avatar.name, frame: NSRect(x: 8, y: top + Layout.cell / 2 - 9, width: Layout.side - 12, height: 18), alignment: .left))
            for (column, variant) in variants.enumerated() {
                let view = SphereView(frame: NSRect(x: Layout.side + CGFloat(column) * Layout.cell, y: top, width: Layout.cell, height: Layout.cell), cell: SphereCell(variant: variant, avatar: avatar, seed: UInt64(17 + row * 7 + column)))
                content.addSubview(view)
                views.append(view)
            }
        }
        let bubbleTop = Layout.header + CGFloat(avatars.count) * Layout.cell + 8
        content.addSubview(label("Bubble size", frame: NSRect(x: 8, y: bubbleTop + Layout.bubble / 2 - 9, width: Layout.side - 12, height: 18), alignment: .left))
        for (column, variant) in variants.enumerated() {
            let disc = NSView(frame: NSRect(x: Layout.side + CGFloat(column) * Layout.cell + (Layout.cell - Layout.bubble) / 2, y: bubbleTop, width: Layout.bubble, height: Layout.bubble))
            disc.wantsLayer = true
            disc.layer?.cornerRadius = Layout.bubble / 2
            disc.layer?.backgroundColor = NSColor(white: 0.2, alpha: 1).cgColor
            content.addSubview(disc)
            let view = SphereView(frame: disc.frame, cell: SphereCell(variant: variant, avatar: avatars[0], seed: UInt64(91 + column)))
            content.addSubview(view)
            views.append(view)
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let time = CACurrentMediaTime() - self.started
            self.views.forEach { $0.render(time: time) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool {
        return true
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
var avatars = [Avatars.assistant, Avatars.initials, Avatars.scene]
var snapshotPath: String?
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--snapshot":
        snapshotPath = arguments.isEmpty ? nil : arguments.removeFirst()
    case "--avatar":
        if !arguments.isEmpty, let avatar = Avatars.load(arguments.removeFirst()) {
            avatars.append(avatar)
        }
    default:
        break
    }
}

guard ChatNeuralRenderer.shared != nil else {
    print("Metal is not available")
    exit(1)
}

if let snapshotPath {
    snapshot(avatars: avatars, times: [1.2, 2.6], path: snapshotPath)
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = LabWindow(avatars: avatars)
app.delegate = delegate
app.run()
