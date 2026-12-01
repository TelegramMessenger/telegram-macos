import CoreGraphics
import Foundation
import Metal
import simd

enum DuckStyle: UInt8 {
    case blue = 0
    case clear = 1
    case yellow = 2
}

struct DuckLook {
    var top: SIMD4<Float>
    var bottom: SIMD4<Float>
    var rim: SIMD4<Float>
    var shape: SIMD4<Float>
    var glass: Bool

    init(top: SIMD4<Float>, bottom: SIMD4<Float>? = nil, rim: SIMD4<Float>, rimPower: Float, rimStrength: Float, shine: Float, sharpness: Float, glass: Bool = false) {
        self.top = top
        self.bottom = bottom ?? top
        self.rim = rim
        self.shape = SIMD4<Float>(rimPower, rimStrength, shine, sharpness)
        self.glass = glass
    }

    static func rgb(_ hex: UInt32, _ alpha: Float = 1) -> SIMD4<Float> {
        return SIMD4<Float>(Float((hex >> 16) & 0xff) / 255, Float((hex >> 8) & 0xff) / 255, Float(hex & 0xff) / 255, alpha)
    }
}

enum DuckPalette {
    static func look(material: String, object: String, style: DuckStyle) -> DuckLook {
        if style == .yellow, object == "beak", family(material) == "beak" {
            return look(material: "beak_3d", object: "", style: style)
        }
        return look(material: material, style: style)
    }

    static func look(material: String, style: DuckStyle) -> DuckLook {
        func rgb(_ hex: UInt32, _ alpha: Float = 1) -> SIMD4<Float> {
            return DuckLook.rgb(hex, alpha)
        }
        switch (DuckPalette.family(material), style) {
        case ("glass", .blue):
            return DuckLook(top: rgb(0xf2feff, 0.2), bottom: rgb(0xd2f7fc, 0.26), rim: rgb(0x58dcef, 0.97), rimPower: 1.5, rimStrength: 1, shine: 0.32, sharpness: 12, glass: true)
        case ("glass", .clear):
            return DuckLook(top: rgb(0xffffff, 0.18), bottom: rgb(0xfbf3e2, 0.24), rim: rgb(0xe9bd72, 0.96), rimPower: 1.5, rimStrength: 1, shine: 0.3, sharpness: 12, glass: true)
        case ("glass", .yellow):
            return DuckLook(top: rgb(0xfffb55), bottom: rgb(0xf6d243), rim: rgb(0xffe468), rimPower: 2.4, rimStrength: 0.45, shine: 0.35, sharpness: 34)
        case ("lens", _):
            return DuckLook(top: rgb(0xe2fbe6, 0.92), rim: rgb(0x9fe9e3, 0.98), rimPower: 1.6, rimStrength: 1, shine: 0.1, sharpness: 30)
        case ("beak3d", _):
            return DuckLook(top: rgb(0xff7a3a), bottom: rgb(0xe8401c), rim: rgb(0xff9a5a), rimPower: 3, rimStrength: 0.4, shine: 0.45, sharpness: 26)
        case ("beak", _):
            return DuckLook(top: rgb(0xfffdc8), bottom: rgb(0xf6ebb0), rim: rgb(0xfff6c8), rimPower: 3, rimStrength: 0.3, shine: 0.08, sharpness: 24)
        case ("mouth", .yellow):
            return DuckLook(top: rgb(0xc8321e), bottom: rgb(0x8e1a10), rim: rgb(0xe04a30), rimPower: 3, rimStrength: 0.3, shine: 0.2, sharpness: 24)
        case ("mouth", _):
            return DuckLook(top: rgb(0xe9d690), bottom: rgb(0xd8c47a), rim: rgb(0xf2e2a8), rimPower: 3, rimStrength: 0.3, shine: 0.05, sharpness: 24)
        case ("eyes", .yellow):
            return DuckLook(top: rgb(0x16181c), rim: rgb(0x2a2e34), rimPower: 3, rimStrength: 0.4, shine: 0.9, sharpness: 60)
        case ("eyes", .clear):
            return DuckLook(top: rgb(0x3a3528), rim: rgb(0x4a4434), rimPower: 3, rimStrength: 0.2, shine: 0.15, sharpness: 50)
        case ("eyes", _):
            return DuckLook(top: rgb(0x1d2529), rim: rgb(0x2a343a), rimPower: 3, rimStrength: 0.2, shine: 0.15, sharpness: 50)
        case ("metal", _):
            return DuckLook(top: rgb(0xc9ccd0), bottom: rgb(0x8d9196), rim: rgb(0xe8eaec), rimPower: 2, rimStrength: 0.4, shine: 0.5, sharpness: 30)
        case ("brown", _):
            return DuckLook(top: rgb(0xe0a46a), bottom: rgb(0xb8783e), rim: rgb(0xf0bc85), rimPower: 2.5, rimStrength: 0.4, shine: 0.2, sharpness: 18)
        default:
            return DuckLook(top: rgb(0x808080), rim: rgb(0xa0a0a0), rimPower: 2, rimStrength: 0.3, shine: 0.1, sharpness: 16)
        }
    }

    static func family(_ material: String) -> String {
        switch material {
        case "rim", "body", "body_ages":
            return "glass"
        case "lens":
            return "lens"
        case "beak", "logo":
            return "beak"
        case "beak_3d":
            return "beak3d"
        case "mouth", "darkred":
            return "mouth"
        case "eyes":
            return "eyes"
        case "aluminium", "metal":
            return "metal"
        case "brown":
            return "brown"
        default:
            return material
        }
    }
}

struct DuckFrame {
    var pose: Int
    var sample: Double
    var style: DuckStyle
    var keys: [String: Float] = [:]
    var adds: [String: Float] = [:]
    var look = SIMD2<Float>(0, 0)
    var dim: Float = 0
}

final class DuckRenderer {
    static let sampleCount = 4
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    let rig: DuckRig
    private let queue: MTLCommandQueue
    private let solid: MTLRenderPipelineState
    private let clear: MTLRenderPipelineState
    private let writes: MTLDepthStencilState
    private let reads: MTLDepthStencilState
    private let empty: MTLBuffer
    private var meshes: [Mesh] = []
    private var centers: [SIMD3<Float>] = []
    private var targets: (size: SIMD2<Int>, color: MTLTexture, depth: MTLTexture)?

    private struct Mesh {
        let positions: MTLBuffer
        let normals: MTLBuffer
        let deltas: MTLBuffer?
        let normalDeltas: MTLBuffer?
        let index: MTLBuffer
        let source: DuckRigMesh
    }

    private struct PartUniforms {
        var model: simd_float4x4
        var projection: simd_float4x4
        var normal0: SIMD4<Float>
        var normal1: SIMD4<Float>
        var normal2: SIMD4<Float>
        var shift: SIMD4<Float>
        var keys: UInt32
        var count: UInt32
        var pad0: UInt32 = 0
        var pad1: UInt32 = 0
    }

    private struct LookUniforms {
        var top: SIMD4<Float>
        var bottom: SIMD4<Float>
        var rim: SIMD4<Float>
        var shape: SIMD4<Float>
        var extra: SIMD4<Float>
    }

    init?(rig: DuckRig, device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: DuckRenderer.shader, options: nil), let vertex = library.makeFunction(name: "duckVertex"), let fragment = library.makeFunction(name: "duckFragment") else {
            return nil
        }
        func pipeline(blending: Bool) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.sampleCount = DuckRenderer.sampleCount
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = DuckRenderer.pixelFormat
            color.isBlendingEnabled = true
            color.rgbBlendOperation = .add
            color.alphaBlendOperation = .add
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            _ = blending
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        let write = MTLDepthStencilDescriptor()
        write.depthCompareFunction = .lessEqual
        write.isDepthWriteEnabled = true
        let read = MTLDepthStencilDescriptor()
        read.depthCompareFunction = .lessEqual
        read.isDepthWriteEnabled = false
        guard let solid = pipeline(blending: false), let clear = pipeline(blending: true), let writes = device.makeDepthStencilState(descriptor: write), let reads = device.makeDepthStencilState(descriptor: read), let empty = device.makeBuffer(length: 16, options: .storageModeShared) else {
            return nil
        }
        self.device = device
        self.rig = rig
        self.queue = queue
        self.solid = solid
        self.clear = clear
        self.writes = writes
        self.reads = reads
        self.empty = empty
        for source in rig.meshes {
            let make: (Int, Int) -> MTLBuffer? = { offset, count in
                rig.bytes(offset, count) { raw in
                    raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: max(count, 16), options: .storageModeShared) }
                }
            }
            guard let positions = make(source.positions, source.vertexBytes), let normals = make(source.normals, source.vertexBytes), let index = make(source.index, source.indexBytes) else {
                return nil
            }
            let keyed = !source.keys.isEmpty
            let deltas = keyed ? make(source.deltas, source.deltaBytes) : nil
            let normalDeltas = keyed ? make(source.normalDeltas, source.deltaBytes) : nil
            if keyed, deltas == nil || normalDeltas == nil {
                return nil
            }
            centers.append(rig.bytes(source.positions, source.vertexBytes) { raw -> SIMD3<Float> in
                var sum = SIMD3<Float>(0, 0, 0)
                for i in 0 ..< source.vertices {
                    sum += SIMD3<Float>(DuckRig.half(raw.loadUnaligned(fromByteOffset: i * 6, as: UInt16.self)), DuckRig.half(raw.loadUnaligned(fromByteOffset: i * 6 + 2, as: UInt16.self)), DuckRig.half(raw.loadUnaligned(fromByteOffset: i * 6 + 4, as: UInt16.self)))
                }
                return sum / Float(max(source.vertices, 1))
            })
            meshes.append(Mesh(positions: positions, normals: normals, deltas: deltas, normalDeltas: normalDeltas, index: index, source: source))
        }
    }

    func anchor(_ object: String, in frame: DuckFrame) -> SIMD2<Float>? {
        guard rig.poses.indices.contains(frame.pose), let part = rig.poses[frame.pose].parts.first(where: { $0.object == object }) else {
            return nil
        }
        let model = rig.matrix(part, at: frame.sample)
        let clip = rig.poses[frame.pose].projection * (model * SIMD4<Float>(centers[part.mesh], 1))
        let shift = object.hasPrefix("eye") ? frame.look : frame.look * 0.3
        return SIMD2<Float>(clip.x, clip.y) + shift
    }

    func makeCommandBuffer() -> MTLCommandBuffer? {
        return queue.makeCommandBuffer()
    }

    private func attachments(_ width: Int, _ height: Int) -> (color: MTLTexture, depth: MTLTexture)? {
        let size = SIMD2<Int>(width, height)
        if let targets, targets.size == size {
            return (targets.color, targets.depth)
        }
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: DuckRenderer.pixelFormat, width: width, height: height, mipmapped: false)
        color.textureType = .type2DMultisample
        color.sampleCount = DuckRenderer.sampleCount
        color.usage = .renderTarget
        color.storageMode = .private
        let depth = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depth.textureType = .type2DMultisample
        depth.sampleCount = DuckRenderer.sampleCount
        depth.usage = .renderTarget
        depth.storageMode = .private
        guard let colorTexture = device.makeTexture(descriptor: color), let depthTexture = device.makeTexture(descriptor: depth) else {
            return nil
        }
        targets = (size, colorTexture, depthTexture)
        return (colorTexture, depthTexture)
    }

    func encode(_ frame: DuckFrame, into target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        guard rig.poses.indices.contains(frame.pose), let (color, depth) = attachments(target.width, target.height) else {
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        let pose = rig.poses[frame.pose]
        var opaque: [(DuckRigPart, DuckRigMesh.Submesh, DuckLook)] = []
        var glass: [(DuckRigPart, DuckRigMesh.Submesh, DuckLook)] = []
        for part in pose.parts {
            for submesh in rig.meshes[part.mesh].submeshes {
                let look = DuckPalette.look(material: submesh.material, object: part.object, style: frame.style)
                if look.glass {
                    glass.append((part, submesh, look))
                } else {
                    opaque.append((part, submesh, look))
                }
            }
        }
        encoder.setFrontFacing(.counterClockwise)
        var weights: [Float] = []
        func draw(_ part: DuckRigPart, _ submesh: DuckRigMesh.Submesh, _ look: DuckLook) {
            let mesh = meshes[part.mesh]
            let model = rig.matrix(part, at: frame.sample)
            rig.weights(part, at: frame.sample, into: &weights)
            for (index, key) in mesh.source.keys.enumerated() {
                let name = "\(part.object):\(key)"
                if let value = frame.keys[name] {
                    weights[index] = value
                }
                if let value = frame.adds[name] {
                    weights[index] = min(max(weights[index] + value, 0), 1)
                }
            }
            let linear = simd_float3x3(SIMD3<Float>(model.columns.0.x, model.columns.0.y, model.columns.0.z), SIMD3<Float>(model.columns.1.x, model.columns.1.y, model.columns.1.z), SIMD3<Float>(model.columns.2.x, model.columns.2.y, model.columns.2.z))
            let normal = linear.determinant.magnitude > 1e-12 ? linear.inverse.transpose : linear
            let eye = part.object.hasPrefix("eye")
            let shift = eye ? frame.look : frame.look * 0.3
            var uniforms = PartUniforms(model: model, projection: pose.projection, normal0: SIMD4<Float>(normal.columns.0, 0), normal1: SIMD4<Float>(normal.columns.1, 0), normal2: SIMD4<Float>(normal.columns.2, 0), shift: SIMD4<Float>(shift.x, shift.y, 0, 0), keys: UInt32(mesh.source.keys.count), count: UInt32(mesh.source.vertices))
            var shading = LookUniforms(top: look.top, bottom: look.bottom, rim: look.rim, shape: look.shape, extra: SIMD4<Float>(frame.dim, look.glass ? 1 : 0, 0, 0))
            encoder.setCullMode(look.glass ? .back : .none)
            encoder.setVertexBuffer(mesh.positions, offset: 0, index: 0)
            encoder.setVertexBuffer(mesh.normals, offset: 0, index: 1)
            encoder.setVertexBuffer(mesh.deltas ?? empty, offset: 0, index: 2)
            encoder.setVertexBuffer(mesh.normalDeltas ?? empty, offset: 0, index: 3)
            if weights.isEmpty {
                encoder.setVertexBuffer(empty, offset: 0, index: 4)
            } else {
                encoder.setVertexBytes(weights, length: weights.count * MemoryLayout<Float>.stride, index: 4)
            }
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<PartUniforms>.stride, index: 5)
            encoder.setFragmentBytes(&shading, length: MemoryLayout<LookUniforms>.stride, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: submesh.count, indexType: mesh.source.wide ? .uint32 : .uint16, indexBuffer: mesh.index, indexBufferOffset: submesh.start * (mesh.source.wide ? 4 : 2))
        }
        encoder.setRenderPipelineState(solid)
        encoder.setDepthStencilState(writes)
        for (part, submesh, look) in opaque {
            draw(part, submesh, look)
        }
        encoder.setRenderPipelineState(clear)
        encoder.setDepthStencilState(writes)
        for (part, submesh, look) in glass.sorted(by: { ($0.0.object == "head" ? 0 : 1) < ($1.0.object == "head" ? 0 : 1) }) {
            draw(part, submesh, look)
        }
        encoder.endEncoding()
    }

    private var readback: MTLTexture?

    func render(_ frame: DuckFrame, width: Int, height: Int, into pixels: UnsafeMutableRawPointer, bytesPerRow: Int) -> Bool {
        guard width > 0, height > 0, bytesPerRow >= width * 4, let target = readbackTexture(width, height), let buffer = queue.makeCommandBuffer() else {
            return false
        }
        encode(frame, into: target, commandBuffer: buffer)
        if target.storageMode == .managed, let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else {
            return false
        }
        target.getBytes(pixels, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return true
    }

    private func readbackTexture(_ width: Int, _ height: Int) -> MTLTexture? {
        if let readback, readback.width == width, readback.height == height {
            return readback
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: DuckRenderer.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        readback = device.makeTexture(descriptor: descriptor)
        return readback
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Part {
        float4x4 model;
        float4x4 projection;
        float4 normal0;
        float4 normal1;
        float4 normal2;
        float4 shift;
        uint keys;
        uint count;
        uint pad0;
        uint pad1;
    };

    struct Look {
        float4 top;
        float4 bottom;
        float4 rim;
        float4 shape;
        float4 extra;
    };

    struct Varyings {
        float4 position [[position]];
        float3 normal;
    };

    vertex Varyings duckVertex(uint vid [[vertex_id]],
                               const device packed_half3 *positions [[buffer(0)]],
                               const device packed_half3 *normals [[buffer(1)]],
                               const device packed_half3 *deltas [[buffer(2)]],
                               const device packed_half3 *normalDeltas [[buffer(3)]],
                               const device float *weights [[buffer(4)]],
                               constant Part &part [[buffer(5)]]) {
        float3 p = float3(positions[vid]);
        float3 n = float3(normals[vid]);
        for (uint k = 0; k < part.keys; k++) {
            float w = weights[k];
            if (w != 0.0) {
                p += w * float3(deltas[k * part.count + vid]);
                n += w * float3(normalDeltas[k * part.count + vid]);
            }
        }
        Varyings out;
        float4 clip = part.projection * (part.model * float4(p, 1.0));
        clip.xy += part.shift.xy;
        clip.y = clip.y;
        out.position = clip;
        float3x3 normalMatrix = float3x3(part.normal0.xyz, part.normal1.xyz, part.normal2.xyz);
        out.normal = normalMatrix * n;
        return out;
    }

    fragment float4 duckFragment(Varyings in [[stage_in]], bool front [[front_facing]], constant Look &look [[buffer(0)]]) {
        float3 n = normalize(in.normal);
        if (n.z < 0.0 && look.extra.y < 0.5) {
            n = -n;
        }
        float facing = saturate(n.z);
        float g = saturate(n.y * 0.5 + 0.5);
        float4 base = mix(look.bottom, look.top, g);
        float f = pow(1.0 - facing, look.shape.x) * look.shape.y;
        float3 color = mix(base.rgb, look.rim.rgb, saturate(f));
        float alpha = mix(base.a, look.rim.a, saturate(f));
        float3 light = normalize(float3(-0.45, 0.65, 0.62));
        float3 halfway = normalize(light + float3(0.0, 0.0, 1.0));
        float shine = pow(saturate(dot(n, halfway)), look.shape.w) * look.shape.z;
        color += shine;
        alpha = saturate(max(alpha, shine));
        float grey = dot(color, float3(0.299, 0.587, 0.114));
        color = mix(color, float3(grey), look.extra.x * 0.8);
        return float4(saturate(color) * alpha, alpha);
    }
    """
}
