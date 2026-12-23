import Foundation
import Metal

public protocol LoomParticleProgram {
    static var bundle: Bundle? { get }
    static var initialize: String { get }
    static var update: String { get }
    static var vertex: String { get }
    static var fragment: String { get }
}

public extension LoomParticleProgram {
    static func library(device: MTLDevice) -> MTLLibrary? {
        guard let bundle else { return nil }
        return try? device.makeDefaultLibrary(bundle: bundle)
    }

    static var available: Bool {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return LoomParticleCompute<Self>(device: device) != nil && LoomParticleRender<Self>(device: device) != nil
    }
}

public enum LoomAppleSilicon {
    public static let generation: Int = {
        #if arch(arm64)
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return 0 }
        var brand = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0) == 0 else { return 0 }
        let words = String(cString: brand).split(whereSeparator: { $0.isWhitespace })
        return words.first(where: { $0.first == "M" }).flatMap { Int($0.dropFirst()) } ?? 0
        #else
        return 0
        #endif
    }()
}

open class LoomParticleRender<Program: LoomParticleProgram> {
    public let pipelineState: MTLRenderPipelineState

    public required init?(device: MTLDevice) {
        guard let library = Program.library(device: device),
              let state = LoomSnapshotPipeline.blended(library: library, vertex: Program.vertex, fragment: Program.fragment, destinationAlpha: .one) else { return nil }
        pipelineState = state
    }
}

open class LoomParticleCompute<Program: LoomParticleProgram> {
    fileprivate let initialize: MTLComputePipelineState
    fileprivate let update: MTLComputePipelineState

    public required init?(device: MTLDevice) {
        guard let library = Program.library(device: device),
              let start = library.makeFunction(name: Program.initialize), let step = library.makeFunction(name: Program.update),
              let first = try? device.makeComputePipelineState(function: start),
              let next = try? device.makeComputePipelineState(function: step) else { return nil }
        initialize = first
        update = next
    }
}

open class LoomParticleTexture {
    private let texture: MTLTexture
    private var initialized = false

    public init?(image: LoomTextureSource, device: MTLDevice) {
        guard let texture = image.upload(to: device, privateStorage: false) else { return nil }
        self.texture = texture
    }

    public func advance<P>(_ encoder: MTLComputeCommandEncoder, state: LoomParticleCompute<P>, buffer: MTLBuffer,
                           groupWidth: Int, groups: Int, resolution: SIMD2<UInt32>, phase: Float, step: Float) {
        guard groupWidth > 0, groups > 0, groups <= buffer.length / MemoryLayout<Float>.stride / 5 / groupWidth,
              UInt64(resolution.x) * UInt64(resolution.y) <= UInt64(groups * groupWidth) else { return }
        let threads = MTLSize(width: groupWidth, height: 1, depth: 1)
        let grid = MTLSize(width: groups, height: 1, depth: 1)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        if !initialized {
            encoder.setComputePipelineState(state.initialize)
            encoder.dispatchThreadgroups(grid, threadsPerThreadgroup: threads)
            initialized = true
        }
        guard step != 0 else { return }
        var resolution = resolution, phase = phase, step = step
        encoder.setComputePipelineState(state.update)
        encoder.setBytes(&resolution, length: 8, index: 1)
        encoder.setBytes(&phase, length: 4, index: 2)
        encoder.setBytes(&step, length: 4, index: 3)
        encoder.dispatchThreadgroups(grid, threadsPerThreadgroup: threads)
    }

    public func draw(_ encoder: MTLRenderCommandEncoder, buffer: MTLBuffer, rect: SIMD4<Float>, size: CGSize, resolution: SIMD2<UInt32>) {
        let count = UInt64(resolution.x) * UInt64(resolution.y)
        guard initialized, count > 0, count <= UInt64(buffer.length / MemoryLayout<Float>.stride / 5) else { return }
        var rect = rect, dimensions = SIMD2(Float(size.width), Float(size.height)), resolution = resolution
        encoder.setVertexBytes(&rect, length: 16, index: 0)
        encoder.setVertexBytes(&dimensions, length: 8, index: 1)
        encoder.setVertexBytes(&resolution, length: 8, index: 2)
        encoder.setVertexBuffer(buffer, offset: 0, index: 3)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: Int(count))
    }
}
