import Foundation
import Colors
import ImageIO
import Metal
import LoomUI
@testable import LoomAppKit
import XCTest
@testable import LockdownDialogs

final class ConfirmationParticleRenderingTests: XCTestCase {
    private static let originalSource = """

    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float4 color; float4 view; float4 caption; float4 track; };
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

    private func texture(_ device: MTLDevice, width: Int, height: Int) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func bytes(_ texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func save(_ bytes: [UInt8], width: Int, height: Int, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["PARTICLE_SNAPSHOT_DIR"] else { return }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    private func encodeOriginal(_ values: [SIMD4<Float>], size: CGSize, background: PlatformColor, texture: MTLTexture, command: MTLCommandBuffer, device: MTLDevice, dust: MTLRenderPipelineState, track: MTLRenderPipelineState, canvasSize: CGSize?, trackOrigin: CGPoint, drawsTrack: Bool, drawsAsh: Bool, caption: MTLTexture?) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let rgb = background.sRGB
        let canvas = canvasSize ?? CGSize(width: size.width, height: size.height + ConfirmationParticles.overflow * 2)
        var uniforms = (SIMD4<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1), SIMD4(Float(canvas.width), Float(canvas.height), 2, 0.4), SIMD4<Float>(40, 12, 250, 22), SIMD4(Float(trackOrigin.x), Float(trackOrigin.y), Float(size.width), Float(size.height)))
        encoder.setVertexBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
        encoder.setVertexBytes(values, length: values.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentBytes(values, length: values.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentTexture(caption, index: 0)
        if drawsTrack {
            encoder.setRenderPipelineState(track)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        if drawsAsh {
            encoder.setRenderPipelineState(dust)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: ConfirmationParticles.instanceCount)
        }
        encoder.endEncoding()
    }

    private func makePipeline() throws -> LoomHostedSpritePipeline {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..")
        let source = try String(contentsOf: root.appendingPathComponent("Resources/shaders/LockdownParticles.metal"), encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        return try XCTUnwrap(LoomHostedSpritePipeline(library: library, name: "lockdown"))
    }

    private func mask(_ field: ConfirmationParticleField) -> LoomHostedSpritePipeline.Mask? { field.caption as? LoomHostedSpritePipeline.Mask }

    func testTwoSlidersKeepTheirOwnCaption() throws {
        let shared = try makePipeline()
        let first = ConfirmationParticleField(pipeline: shared)
        let second = ConfirmationParticleField(pipeline: shared)
        let label = LoomCoreTextBackend.Label(input: NSAttributedString(string: "Slide"))
        let rect = CGRect(x: 10, y: 5, width: 48, height: 17)
        first.prepareCaption(label, rect: rect, scale: 2)
        let texture = try XCTUnwrap(mask(first)?.texture)
        XCTAssertNil(second.caption)
        second.prepareCaption(label, rect: CGRect(x: 120, y: 4, width: 130, height: 22), scale: 2)
        XCTAssertEqual(first.caption?.rect, rect)
        XCTAssertTrue(mask(first)?.texture === texture)
        XCTAssertEqual(mask(first)?.texture.width, 96)
        XCTAssertEqual(mask(second)?.texture.width, 260)
    }

    func testMissingPipelineKeepsTheStaticTrack() {
        let field = ConfirmationParticleField(pipeline: nil)
        let track = LoomHostedMetalLayer(sprites: nil, framebufferOnly: false, hasBackdrop: true) { _ in }
        let ash = LoomHostedMetalLayer(sprites: nil) { _ in }
        let frame = ConfirmationParticles().advance(size: CGSize(width: 300, height: 46), progress: 0.25, steps: 1)
        XCTAssertNil(field.present(frame, scale: 2, background: .white, track: track, ash: ash))
    }

    func testNormalAnimationMatchesTheOriginalShaderInBothThemes() throws {
        let renderer = try makePipeline()
        let device = renderer.queue.device
        let library = try device.makeLibrary(source: Self.originalSource, options: nil)
        let dust = try XCTUnwrap(LoomSnapshotPipeline.blended(library: library, vertex: "dustVertex", fragment: "dustFragment"))
        let track = try XCTUnwrap(LoomSnapshotPipeline.blended(library: library, vertex: "trackVertex", fragment: "trackFragment"))
        let themes: [(String, PlatformColor)] = [("light", PlatformColor(red: 0.937, green: 0.937, blue: 0.945, alpha: 1)), ("dark", PlatformColor(red: 0.137, green: 0.137, blue: 0.145, alpha: 1))]
        let size = CGSize(width: 330, height: 46)
        let scale: CGFloat = 2
        let trackWidth = Int(size.width * scale)
        let trackHeight = Int((size.height + ConfirmationParticles.overflow * 2) * scale)
        let ashWidth = 370 * Int(scale)
        let ashHeight = 420 * Int(scale)
        let progress: [CGFloat] = [0.2, 0.4, 0.6, 0.8, 0.7, 0.45, 0.2, 0]
        var compared = 0
        for (themeName, background) in themes {
            let particles = ConfirmationParticles()
            var worst = 0
            var differing = 0
            var visible = 0
            var ashBeforeTotal = 0.0
            var ashAfterTotal = 0.0
            var ashBeforeRows = [Double](repeating: 0, count: 8)
            var ashAfterRows = [Double](repeating: 0, count: 8)
            var ashBeforeColumns = [Double](repeating: 0, count: 8)
            var ashAfterColumns = [Double](repeating: 0, count: 8)
            for (index, value) in progress.enumerated() {
                let frame = particles.advance(ConfirmationParticleInput(size: size, progress: value, delta: 1 / 60))
                let values = frame.values
                for ash in [false, true] {
                    let width = ash ? ashWidth : trackWidth
                    let height = ash ? ashHeight : trackHeight
                    let original = try texture(device, width: width, height: height)
                    let updated = try texture(device, width: width, height: height)
                    let canvas: CGSize? = ash ? CGSize(width: CGFloat(ashWidth) / scale, height: CGFloat(ashHeight) / scale) : nil
                    let origin = ash ? CGPoint(x: 20, y: 250) : CGPoint(x: 0, y: ConfirmationParticles.overflow)
                    guard let reference = renderer.queue.makeCommandBuffer(), let current = renderer.queue.makeCommandBuffer() else {
                        XCTFail("command buffer")
                        return
                    }
                    encodeOriginal(values, size: size, background: background, texture: original, command: reference, device: device, dust: dust, track: track, canvasSize: canvas, trackOrigin: origin, drawsTrack: !ash, drawsAsh: ash, caption: renderer.empty.texture)
                    reference.commit()
                    let rgb = background.sRGB
                    let color = SIMD4<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1)
                    let uniforms = frame.uniforms(color: color, scale: scale, phase: 0, caption: .zero, canvas: canvas, origin: origin)
                    renderer.encode(ash ? .sprites(frame.spriteBuffer) : .fill(values, nil), uniforms: uniforms, target: updated, command: current)
                    current.commit()
                    reference.waitUntilCompleted()
                    current.waitUntilCompleted()
                    let before = bytes(original)
                    let after = bytes(updated)
                    var frameDiffering = 0
                    if ash {
                        addCoverage(before, after, width: width, height: height, beforeTotal: &ashBeforeTotal, afterTotal: &ashAfterTotal, beforeRows: &ashBeforeRows, afterRows: &ashAfterRows, beforeColumns: &ashBeforeColumns, afterColumns: &ashAfterColumns)
                        for i in stride(from: 3, to: after.count, by: 4) where after[i] > 0 { visible += 1 }
                    } else {
                        for i in 0..<before.count {
                            let difference = abs(Int(before[i]) - Int(after[i]))
                            worst = max(worst, difference)
                            if difference > 0 { frameDiffering += 1 }
                            if i % 4 == 3 && after[i] > 0 { visible += 1 }
                        }
                    }
                    differing += frameDiffering
                    compared += 1
                    let kind = ash ? "ash" : "track"
                    save(before, width: width, height: height, name: "\(themeName)-\(kind)-\(index)-before")
                    save(after, width: width, height: height, name: "\(themeName)-\(kind)-\(index)-after")
                }
            }
            let ashScale = max(ashBeforeTotal, ashAfterTotal, 1)
            let ashCoverage = abs(ashBeforeTotal - ashAfterTotal) / ashScale
            var ashDistribution = 0.0
            for band in 0..<8 {
                ashDistribution = max(ashDistribution, abs(ashBeforeRows[band] - ashAfterRows[band]) / ashScale)
                ashDistribution = max(ashDistribution, abs(ashBeforeColumns[band] - ashAfterColumns[band]) / ashScale)
            }
            print("particle comparison theme=\(themeName) trackMaxChannelDifference=\(worst) differingChannels=\(differing) visiblePixels=\(visible) ashCoverageDifference=\(ashCoverage) ashDistributionDifference=\(ashDistribution)")
            XCTAssertGreaterThan(visible, 0)
            XCTAssertLessThanOrEqual(worst, 2, "\(themeName) track differs from the original shader")
            XCTAssertLessThanOrEqual(ashCoverage, 0.15, "\(themeName) ash coverage differs from the original shader")
            XCTAssertLessThanOrEqual(ashDistribution, 0.15, "\(themeName) ash distribution differs from the original shader")
        }
        XCTAssertEqual(compared, themes.count * progress.count * 2)
    }

    private func addCoverage(_ before: [UInt8], _ after: [UInt8], width: Int, height: Int, beforeTotal: inout Double, afterTotal: inout Double, beforeRows: inout [Double], afterRows: inout [Double], beforeColumns: inout [Double], afterColumns: inout [Double]) {
        let bands = beforeRows.count
        for y in 0..<height {
            let rowBand = min(bands - 1, y * bands / height)
            for x in 0..<width {
                let columnBand = min(bands - 1, x * bands / width)
                let offset = (y * width + x) * 4 + 3
                let original = Double(before[offset])
                let updated = Double(after[offset])
                beforeTotal += original
                afterTotal += updated
                beforeRows[rowBand] += original
                afterRows[rowBand] += updated
                beforeColumns[columnBand] += original
                afterColumns[columnBand] += updated
            }
        }
    }
}
