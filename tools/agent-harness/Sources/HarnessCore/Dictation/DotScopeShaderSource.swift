import Foundation
import Metal

public enum DotScopeShaderSource {
    public static let vertexFunction = "indicator_vertex"
    public static let fragmentFunction = "dot_scope_fragment"

    public static let metal = """
    #include <metal_stdlib>
    using namespace metal;

    struct Varyings {
        float4 position [[position]];
        float2 uv;
    };

    vertex Varyings indicator_vertex(uint vertex_id [[vertex_id]]) {
        const float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        float2 p = positions[vertex_id];
        Varyings out;
        out.position = float4(p, 0.0, 1.0);
        out.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        return out;
    }

    static float sstep(float edge0, float edge1, float x) {
        float t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }

    static float rounded_box(float2 point, float2 half_size, float radius) {
        float2 q = abs(point) - half_size + radius;
        return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
    }

    static float coverage(float distance, float softness) {
        return sstep(softness, -softness, distance);
    }

    static void composite(thread float4 &destination, float3 color, float alpha_in) {
        float alpha = clamp(alpha_in, 0.0, 1.0);
        destination = float4(
            color * alpha + destination.rgb * (1.0 - alpha),
            alpha + destination.a * (1.0 - alpha));
    }

    static float4 dithered(float4 result_in, float2 position) {
        float4 result = result_in;
        if (result.a > 0.0) {
            float2 pixel = floor(position);
            float n1 = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
            float n2 = fract(
                52.9829189 * fract(dot(pixel + float2(17.0, 31.0), float2(0.06711056, 0.00583715))));
            float dither = ((n1 - n2) / 255.0) * result.a;
            result = float4(clamp(result.rgb + float3(dither), float3(0.0), float3(result.a)), result.a);
        }
        return result;
    }

    struct DotUniforms {
        float2 resolution;
        float backing_scale;
        float width;
        float height;
        float opacity;
        float scale;
        float softness;
        float pitch;
        float columns;
        float rows;
        float glow;
        float grid;
        float live;
        float cool;
        float dark;
        float4 base;
        float4 core;
        float4 plate;
        float4 rim;
        float4 shadow;
        float4 plate_layout;
        float4 island;
        float4 field;
    };

    static float island_distance(float2 point, float4 island) {
        float half_width = island.x;
        float height = island.y;
        float top = island.z;
        float radius = max(island.w, 0.0);
        float fillet = clamp(height * 0.25, 0.0, 6.0);
        float2 body_center = float2(0.0, top + (height - radius) * 0.5);
        float body = rounded_box(point - body_center, float2(half_width, (height + radius) * 0.5), radius);
        float2 q = float2(abs(point.x), point.y);
        float2 square_center = float2(half_width + fillet * 0.5, top + fillet * 0.5);
        float square = rounded_box(q - square_center, float2(fillet * 0.5 + 0.5, fillet * 0.5), 0.0);
        float hollow = fillet - length(q - float2(half_width + fillet, top + fillet));
        return min(body, max(square, hollow));
    }

    static float2 dot_value(constant uint *dots, int index) {
        uint word = dots[index];
        return float2(float(word & 0xffffu), float(word >> 16u)) / 65535.0;
    }

    fragment float4 dot_scope_fragment(Varyings input [[stage_in]], constant DotUniforms &u [[buffer(0)]], constant uint *dots [[buffer(1)]]) {
        float2 uv = input.uv;
        float2 position = uv * u.resolution;
        float scale = max(u.scale, 0.001) * max(u.plate_layout.z, 0.01);
        float2 window_point = (uv * u.resolution - u.resolution * 0.5) / u.backing_scale;
        float2 point = (window_point - u.plate_layout.xy) / scale;
        float pixel = 1.0 / (u.backing_scale * scale);
        float softness = max(u.softness, 0.0);
        float aa = pixel * 0.75 + softness * 0.72;
        float2 half_size = float2(u.width, u.height) * 0.5;
        float radius = clamp(u.field.x, 0.0, u.height * 0.5);
        float distance = rounded_box(point, half_size, radius);
        bool dark = u.dark > 0.5;
        float4 result = float4(0.0);
        bool in_island = u.plate_layout.w > 0.5;
        float island_shape = 1.0;
        if (in_island) {
            float island_aa = 0.75 / u.backing_scale;
            island_shape = coverage(island_distance(window_point, u.island), island_aa);
        }

        float shadow_distance = rounded_box(point - float2(0.0, 3.0), half_size, radius);
        composite(result, u.shadow.rgb, u.shadow.a * (0.5 - 0.5 * tanh(shadow_distance / 6.5)));

        float shape = coverage(distance, aa) * island_shape;
        composite(result, u.plate.rgb, u.plate.a * shape);
        composite(result, u.rim.rgb, u.rim.a * coverage(abs(distance) - 0.3, aa));

        if (u.glow > 0.01) {
            float reach = 34.0 + 20.0 * u.glow;
            float t = clamp(length(point) / reach, 0.0, 1.0);
            float strength = (dark ? 0.3 : 0.19) * 0.55 * min(1.0, u.glow);
            float3 middle = mix(u.base.rgb, u.core.rgb, 0.5);
            composite(result, mix(middle, u.base.rgb, t), strength * (1.0 - t) * shape);
        }

        int columns = int(u.columns + 0.5);
        int rows = int(u.rows + 0.5);
        float pitch = u.pitch;
        float2 center_offset = float2(float(columns) - 1.0, float(rows) - 1.0) * 0.5;
        int i0 = int(rint(point.x / pitch + center_offset.x));
        int j0 = int(rint(point.y / pitch + center_offset.y));
        float unlit = dark ? 0.07 : 0.085;
        float full = dark ? 0.96 : 1.0;
        float curve = dark ? 0.9 : 0.75;
        float presence = 0.5 + 0.5 * max(u.live, u.cool);
        for (int dj = -1; dj <= 1; dj++) {
            for (int di = -1; di <= 1; di++) {
                int i = i0 + di;
                int j = j0 + dj;
                if (i < 0 || j < 0 || i >= columns || j >= rows) {
                    continue;
                }
                float2 center = (float2(float(i), float(j)) - center_offset) * pitch;
                float cap = -rounded_box(center, half_size, radius);
                float mask = sstep(1.4, 4.6, cap);
                if (mask <= 0.0) {
                    continue;
                }
                float2 value = dot_value(dots, j * columns + i);
                float power = max(value.x, 1e-5);
                float fresh = value.y;
                float row = abs(center.y) / half_size.y;
                float floor_alpha = unlit * (1.0 - 0.7 * sstep(0.35, 0.95, row)) * presence * u.grid;
                float alpha = floor_alpha + (full - floor_alpha) * pow(power, curve * mix(1.4, 1.0, fresh));
                float dot_radius = (0.25 + 0.17 * pow(power, 0.6))
                    * mix(1.0, mix(0.82, 1.0, fresh), sstep(0.03, 0.2, power)) * pitch;
                float core = clamp(power * power * 1.1, 0.0, 0.9) * mix(0.3, 1.0, fresh);
                float3 color = mix(u.base.rgb, u.core.rgb, core);
                float from_center = length(point - center);
                if (power > 0.05) {
                    composite(
                        result,
                        color,
                        0.132 * power * power * mask * shape * coverage(from_center - dot_radius * 2.0, aa));
                }
                composite(result, color, alpha * mask * shape * coverage(from_center - dot_radius, aa));
            }
        }

        result *= u.opacity;
        if (in_island) {
            result.a += island_shape * (1.0 - result.a);
        }
        return dithered(result, position);
    }
    """
}

public struct DotScopeUniforms: Equatable {
    public static let notchRadius: Float = 8
    public static let islandRadius: Float = 18
    public static let byteCount = 192

    public var floats: [Float]

    public init(frame: DotFrame, layout: HUDLayout, resolution: SIMD2<Float>, backingScale: Float, dark systemDark: Bool) {
        let pose = frame.pose
        let dark = systemDark || layout.island != nil
        var colors = DotScopePalette(dark: dark, pose: pose, saturation: frame.tuning.saturation)
        if layout.island != nil {
            colors.plate.w = 0
            colors.rim.w = 0
            colors.shadow.w = 0
        }
        var center = layout.center
        if layout.anchorLeft {
            center.x += pose.width * layout.fit / 2
        }
        let island = layout.island.map { Self.islandShape($0, pose) } ?? SIMD4<Float>(0, 0, 0, 0)
        var floats: [Float] = [
            resolution.x, resolution.y, backingScale, pose.width,
            pose.height, pose.opacity, pose.scale, pose.softness,
            frame.tuning.spacing, Float(frame.columns), Float(frame.rows), pose.glow,
            pose.grid, pose.live, pose.cool, dark ? 1 : 0
        ]
        for color in [colors.base, colors.core] {
            floats += [color.x, color.y, color.z, 1]
        }
        for color in [colors.plate, colors.rim, colors.shadow] {
            floats += [color.x, color.y, color.z, color.w]
        }
        floats += [center.x, center.y, layout.fit, layout.island == nil ? 0 : 1]
        floats += [island.x, island.y, island.z, island.w]
        floats += [Self.fieldRadius(layout, pose), 0, 0, 0]
        self.floats = floats
    }

    static func islandShape(_ island: HUDIsland, _ pose: DotScopePose) -> SIMD4<Float> {
        let notchWidth = island.notch.x
        let notchHeight = island.notch.y
        let pad = Float(HUDPlacement.islandPad)
        let grow = pose.reveal
        let halfWidth = notchWidth / 2
        let openHalfWidth = max(pose.width / 2 + Float(HUDPlacement.islandInset), halfWidth)
        let openHeight = notchHeight + 2 * pad + pose.height
        let height = notchHeight + (openHeight - notchHeight) * grow
        return SIMD4<Float>(
            halfWidth + (openHalfWidth - halfWidth) * grow,
            height,
            island.top,
            min(notchRadius + (islandRadius - notchRadius) * min(grow, 1), height / 2)
        )
    }

    static func fieldRadius(_ layout: HUDLayout, _ pose: DotScopePose) -> Float {
        let halfHeight = pose.height / 2
        if layout.island != nil {
            return min(islandRadius - Float(HUDPlacement.islandPad), halfHeight)
        }
        return halfHeight
    }

    public static func packedDots(_ dots: [SIMD2<UInt16>]) -> [UInt32] {
        dots.prefix(DotScopeTuning.maxDots).map { UInt32($0.x) | (UInt32($0.y) << 16) }
    }
}

public enum DotScopeRendererError: Error {
    case noFunction
    case noBuffer
    case noCommandBuffer
}

public final class DotScopeRenderer {
    public let device: MTLDevice
    public let pipeline: MTLRenderPipelineState
    public let queue: MTLCommandQueue
    let dotBuffers: [MTLBuffer]
    var next = 0

    public init(device: MTLDevice, pixelFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        let library = try device.makeLibrary(source: DotScopeShaderSource.metal, options: nil)
        guard let vertex = library.makeFunction(name: DotScopeShaderSource.vertexFunction),
              let fragment = library.makeFunction(name: DotScopeShaderSource.fragmentFunction) else {
            throw DotScopeRendererError.noFunction
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        descriptor.colorAttachments[0].isBlendingEnabled = false
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        guard let queue = device.makeCommandQueue() else { throw DotScopeRendererError.noCommandBuffer }
        self.queue = queue
        var buffers: [MTLBuffer] = []
        for _ in 0..<3 {
            guard let buffer = device.makeBuffer(length: DotScopeTuning.maxDots * 4, options: .storageModeShared) else {
                throw DotScopeRendererError.noBuffer
            }
            buffers.append(buffer)
        }
        dotBuffers = buffers
    }

    public func encode(_ uniforms: DotScopeUniforms, dots: [SIMD2<UInt16>], into texture: MTLTexture, commandBuffer: MTLCommandBuffer) {
        let buffer = dotBuffers[next]
        next = (next + 1) % dotBuffers.count
        let packed = DotScopeUniforms.packedDots(dots)
        let pointer = buffer.contents().bindMemory(to: UInt32.self, capacity: DotScopeTuning.maxDots)
        for index in 0..<DotScopeTuning.maxDots {
            pointer[index] = index < packed.count ? packed[index] : 0
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        uniforms.floats.withUnsafeBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: DotScopeUniforms.byteCount, index: 0)
        }
        encoder.setFragmentBuffer(buffer, offset: 0, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    public func encodeClear(into texture: MTLTexture, commandBuffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        commandBuffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
    }

    public func makeTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        return device.makeTexture(descriptor: descriptor)
    }

    public func renderBGRA(_ uniforms: DotScopeUniforms, dots: [SIMD2<UInt16>], into texture: MTLTexture) throws -> [UInt8] {
        guard let commandBuffer = queue.makeCommandBuffer() else { throw DotScopeRendererError.noCommandBuffer }
        encode(uniforms, dots: dots, into: texture, commandBuffer: commandBuffer)
        if texture.storageMode == .managed, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        bytes.withUnsafeMutableBytes { raw in
            texture.getBytes(raw.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return bytes
    }
}
