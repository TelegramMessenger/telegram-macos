import SceneSimulation
import PlatformServices
import FoundationUtils
import LoomUI
import MetalEngine
import Foundation
import Metal
import LoomAppKit

func isChipM2OrHigher() -> Bool {
    var size = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    var cpuBrand = [CChar](repeating: 0, count: size)
    sysctlbyname("machdep.cpu.brand_string", &cpuBrand, &size, nil, 0)
    let cpuName = String(cString: cpuBrand)
    guard let match = try? NSRegularExpression(pattern: #"M(\d+)"#).firstMatch(in: cpuName, range: NSRange(cpuName.startIndex..., in: cpuName)), let range = Range(match.range(at: 1), in: cpuName), let generation = Int(cpuName[range]) else {
        return false
    }
    return generation >= 2
}

func sceneEffectsResourceBundle() -> Bundle? {
    for candidate in [Bundle.main.resourceURL, Bundle(for: DustLayer.self).resourceURL, Bundle.main.bundleURL] {
        if let url = candidate?.appendingPathComponent("SceneEffects_SceneEffects.bundle"), let bundle = Bundle(url: url) {
            return bundle
        }
    }
    return nil
}

func makeBlendedRenderPipeline(device: MTLDevice, library: MTLLibrary, vertex: String, fragment: String, destinationAlpha: MTLBlendFactor) -> MTLRenderPipelineState? {
    guard let vertexFunction = library.makeFunction(name: vertex), let fragmentFunction = library.makeFunction(name: fragment) else {
        return nil
    }
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = vertexFunction
    descriptor.fragmentFunction = fragmentFunction
    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
    descriptor.colorAttachments[0].isBlendingEnabled = true
    descriptor.colorAttachments[0].rgbBlendOperation = .add
    descriptor.colorAttachments[0].alphaBlendOperation = .add
    descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
    descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
    descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
    descriptor.colorAttachments[0].destinationAlphaBlendFactor = destinationAlpha
    return try? device.makeRenderPipelineState(descriptor: descriptor)
}

private var metalLibraryValue: MTLLibrary?
func metalLibrary(device: MTLDevice) -> MTLLibrary? {
    if let metalLibraryValue {
        return metalLibraryValue
    }

    guard let bundle = sceneEffectsResourceBundle(), let library = try? device.makeDefaultLibrary(bundle: bundle) else {
        return nil
    }
    
    metalLibraryValue = library
    return library
}

public final class DustLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    public static let isAvailable: Bool = {
        #if arch(arm64)
        guard isChipM2OrHigher(), let device = MTLCreateSystemDefaultDevice() else { return false }
        return DustComputeState(device: device) != nil && RenderState(device: device) != nil
        #else
        return false
        #endif
    }()

    public var internalData: MetalEngineSubjectInternalData?
    
    private final class Resources {
        let texture: MTLTexture
        var particleBufferIsInitialized = false
        var particleBuffer: SharedBuffer?

        init?(image: LoomTextureSource) {
            guard let texture = image.upload(to: MetalEngine.shared.device, privateStorage: false) else { return nil }
            self.texture = texture
        }
    }

    private final class RenderState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        init?(device: MTLDevice) {
            guard let library = metalLibrary(device: device), let pipelineState = makeBlendedRenderPipeline(device: device, library: library, vertex: "dustEffectVertex", fragment: "dustEffectFragment", destinationAlpha: .one) else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }

    final class DustComputeState: ComputeState {
        let computePipelineStateInitializeParticle: MTLComputePipelineState
        let computePipelineStateUpdateParticle: MTLComputePipelineState

        required init?(device: MTLDevice) {
            guard let library = metalLibrary(device: device), let initialize = library.makeFunction(name: "dustEffectInitializeParticle"), let initializeState = try? device.makeComputePipelineState(function: initialize), let update = library.makeFunction(name: "dustEffectUpdateParticle"), let updateState = try? device.makeComputePipelineState(function: update) else {
                return nil
            }
            self.computePipelineStateInitializeParticle = initializeState
            self.computePipelineStateUpdateParticle = updateState
        }
    }

    private var updateLink: LoomFrameLink?
    private var batch = DustBatch<Resources>()
    public var animationSpeed: Float = 1.0
    
    public var becameEmpty: (() -> Void)?
    
    override public init() {
        super.init()
        
        self.isOpaque = false
        self.backgroundColor = nil
        
        self.didEnterHierarchy = { [weak self] in
            self?.updateNeedsAnimation()
        }
        self.didExitHierarchy = { [weak self] in
            self?.updateNeedsAnimation()
        }
    }
    
    override public init(layer: Any) {
        super.init(layer: layer)
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func updateItems(deltaTime: Double) {
        let emptied = batch.advance(now: ProcessInfo.processInfo.systemUptime, fallback: deltaTime,
                                    speed: animationSpeed, reduced: Platform.current.accessibility.reduceMotion)
        updateNeedsAnimation()
        if emptied { becameEmpty?() }
    }

    private func updateNeedsAnimation() {
        if !self.batch.items.isEmpty && self.isInHierarchy {
            if self.updateLink == nil {
                self.updateLink = LoomScreenFrames.shared.link(maxFps: 0, { [weak self] deltaTime in
                    guard let self else {
                        return
                    }
                    self.updateItems(deltaTime: deltaTime)
                    self.setNeedsUpdate()
                })
                self.setNeedsUpdate()
            }
        } else {
            self.updateLink = nil
            batch.pause()
        }
    }
    
    @discardableResult
    public func addItem(frame: CGRect, image: LoomTextureSource) -> Bool {
        guard Self.isAvailable, batch.add(frame: frame, reduced: Platform.current.accessibility.reduceMotion,
                                          resource: { Resources(image: image) }) else { return false }
        self.updateNeedsAnimation()
        self.setNeedsUpdate()
        return true
    }
    
    public func update(context: MetalEngineSubjectContext) {
        guard !batch.items.isEmpty, let surface = DustSurface(bounds.size) else { return }
        for item in batch.items where item.resource.particleBuffer == nil {
            item.resource.particleBuffer = MetalEngine.shared.sharedBuffer(spec: BufferSpec(length: item.allocation.bytes))
        }
        let lastTimeStep = batch.takeStep()

        let _ = context.compute(state: DustComputeState.self, commands: { [weak self] commandBuffer, state in
            guard let self, let computeEncoder = commandBuffer.makeComputeCommandEncoder() else { return }
            for item in self.batch.items {
                guard let particleBuffer = item.resource.particleBuffer else { continue }
                let threadgroupSize = MTLSize(width: DustAllocation.groupWidth, height: 1, depth: 1)
                let threadgroupCount = MTLSize(width: item.allocation.groups, height: 1, depth: 1)
                computeEncoder.setBuffer(particleBuffer.buffer, offset: 0, index: 0)
                if !item.resource.particleBufferIsInitialized {
                    item.resource.particleBufferIsInitialized = true
                    computeEncoder.setComputePipelineState(state.computePipelineStateInitializeParticle)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }
                if lastTimeStep != 0.0 {
                    computeEncoder.setComputePipelineState(state.computePipelineStateUpdateParticle)
                    var particleCount = item.allocation.resolution
                    computeEncoder.setBytes(&particleCount, length: 4 * 2, index: 1)
                    var phase = item.phase
                    computeEncoder.setBytes(&phase, length: 4, index: 2)
                    var timeStep = lastTimeStep
                    computeEncoder.setBytes(&timeStep, length: 4, index: 3)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }
            }
            computeEncoder.endEncoding()
        })
        context.renderToLayer(spec: RenderLayerSpec(size: RenderSize(width: surface.width, height: surface.height)), state: RenderState.self, layer: self, commands: { [weak self] encoder, placement in
            guard let self else { return }
            for item in self.batch.items {
                guard let particleBuffer = item.resource.particleBuffer else { continue }
                guard var rect = surface.rect(for: item.frame, in: placement.effectiveRect) else { continue }
                encoder.setVertexBytes(&rect, length: 4 * 4, index: 0)
                var size = SIMD2<Float>(Float(item.frame.width), Float(item.frame.height))
                encoder.setVertexBytes(&size, length: 4 * 2, index: 1)
                var particleResolution = item.allocation.resolution
                encoder.setVertexBytes(&particleResolution, length: 4 * 2, index: 2)
                encoder.setVertexBuffer(particleBuffer.buffer, offset: 0, index: 3)
                encoder.setFragmentTexture(item.resource.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: item.allocation.count)
            }
        })
    }
}

public func ApplyDustAnimation(in window: PlatformWindow, frame: CGRect, image: LoomTextureSource, superview: DustLayer? = nil) -> DustLayer? {
    applyDustAnimations(in: window, superview: superview) { view in
        guard let content = window.contentHost else { return false }
        return view.addItem(frame: content.rect(frame, fromHost: nil), image: image)
    }
}

public func ApplyDustAnimations(for views: [LoomView], superview: DustLayer? = nil) -> DustLayer? {
    guard let window = views.first?.window else { return nil }
    return applyDustAnimations(in: window, superview: superview) { view in
        var started = false
        for source in views where source.window === window {
            if let image = source.snapshotBitmap(in: source.bounds)?.cgImage, view.addItem(frame: source.rect(source.bounds, toHost: window.contentHost), image: image) {
                started = true
            }
        }
        return started
    }
}

private func applyDustAnimations(in window: PlatformWindow, superview: DustLayer?, add: (DustLayer) -> Bool) -> DustLayer? {
    guard DustLayer.isAvailable, let content = window.contentHost as? MacSnapshotHost, let contentLayer = content.layer else { return nil }
    let existing = superview.flatMap { $0.superlayer === contentLayer ? $0 : nil }
    let view = existing ?? DustLayer()
    if existing == nil {
        view.frame = content.bounds
        view.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        contentLayer.addSublayer(MetalEngine.shared.rootLayer)
        contentLayer.addSublayer(view)
        view.isInHierarchy = true
        view.becameEmpty = { [weak view] in
            view?.removeFromSuperlayer()
        }
    }
    guard add(view) else {
        if existing == nil { view.removeFromSuperlayer() }
        return nil
    }
    return view
}
