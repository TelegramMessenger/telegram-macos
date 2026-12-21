import LoomAppKit; import FoundationUtils
import LoomUI
import MetalEngine
import MetalKit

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

private final class BundleMarker: NSObject {
}

private let preferredRenderScale: CGFloat = 3.0
private let maxRenderWidth: CGFloat = 8192.0
private let maxRenderHeight: CGFloat = 16384.0

func sceneEffectsResourceBundle() -> Bundle? {
    for candidate in [Bundle.main.resourceURL, Bundle(for: BundleMarker.self).resourceURL, Bundle.main.bundleURL] {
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
    
    private final class Item {
        let frame: CGRect
        let texture: MTLTexture
        
        var phase: Float = 0.35
        var particleBufferIsInitialized: Bool = false
        var particleBuffer: SharedBuffer?
        
        init?(frame: CGRect, image: NSImage) {
            self.frame = frame
            
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let texture = try? MTKTextureLoader(device: MetalEngine.shared.device).newTexture(cgImage: cgImage, options: [.SRGB: false as NSNumber]) else {
                return nil
            }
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
    private var items: [Item] = []
    private var lastTimeStep: Double = 0.02
    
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
    
    private var lastUpdateTimestamp: Double?
    
    private func updateItems(deltaTime: Double) {
        let timestamp = CACurrentMediaTime()
        let localDeltaTime = self.lastUpdateTimestamp.map { timestamp - $0 } ?? 0.0
        self.lastUpdateTimestamp = timestamp
        let deltaTimeValue = localDeltaTime <= 0.001 || localDeltaTime >= 0.2 ? deltaTime : localDeltaTime
        self.lastTimeStep = deltaTimeValue
        
        var didRemoveItems = false
        for i in (0 ..< self.items.count).reversed() {
            self.items[i].phase += Float(deltaTimeValue) * self.animationSpeed
            
            if self.items[i].phase >= 3.0 {
                self.items.remove(at: i)
                didRemoveItems = true
            }
        }
        self.updateNeedsAnimation()
        
        if didRemoveItems && self.items.isEmpty {
            self.becameEmpty?()
        }
    }
    
    private func updateNeedsAnimation() {
        if !self.items.isEmpty && self.isInHierarchy {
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
        }
    }
    
    @discardableResult
    public func addItem(frame: CGRect, image: NSImage) -> Bool {
        guard Self.isAvailable, frame.width >= 1, frame.height >= 1, let item = Item(frame: frame, image: image) else { return false }
        self.items.append(item)
        self.updateNeedsAnimation()
        self.setNeedsUpdate()
        return true
    }
    
    public func update(context: MetalEngineSubjectContext) {
        if self.bounds.isEmpty || self.items.isEmpty {
            return
        }
        
        let containerSize = self.bounds.size
        
        for item in self.items where item.particleBuffer == nil {
            item.particleBuffer = MetalEngine.shared.sharedBuffer(spec: BufferSpec(length: Int(item.frame.width) * Int(item.frame.height) * 4 * (4 + 1)))
        }
        
        let lastTimeStep = self.lastTimeStep
        self.lastTimeStep = 0.0
        
        let _ = context.compute(state: DustComputeState.self, commands: { [weak self] commandBuffer, state in
            guard let self else {
                return
            }
            guard let computeEncoder = commandBuffer.makeComputeCommandEncoder() else {
                return
            }
            
            for item in self.items {
                guard let particleBuffer = item.particleBuffer else {
                    continue
                }
                
                let itemFrame = item.frame
                let particleColumnCount = Int(itemFrame.width)
                let particleRowCount = Int(itemFrame.height)
                
                let threadgroupSize = MTLSize(width: 32, height: 1, depth: 1)
                let threadgroupCount = MTLSize(width: (particleRowCount * particleColumnCount + threadgroupSize.width - 1) / threadgroupSize.width, height: 1, depth: 1)
                
                computeEncoder.setBuffer(particleBuffer.buffer, offset: 0, index: 0)
                
                if !item.particleBufferIsInitialized {
                    item.particleBufferIsInitialized = true
                    computeEncoder.setComputePipelineState(state.computePipelineStateInitializeParticle)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }
                
                if lastTimeStep != 0.0 {
                    computeEncoder.setComputePipelineState(state.computePipelineStateUpdateParticle)
                    var particleCount = SIMD2<UInt32>(UInt32(particleColumnCount), UInt32(particleRowCount))
                    computeEncoder.setBytes(&particleCount, length: 4 * 2, index: 1)
                    var phase = item.phase
                    computeEncoder.setBytes(&phase, length: 4, index: 2)
                    var timeStep: Float = Float(lastTimeStep)
                    timeStep *= 2.0
                    computeEncoder.setBytes(&timeStep, length: 4, index: 3)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }
            }
            
            computeEncoder.endEncoding()
        })
        
        let renderScale = min(preferredRenderScale, maxRenderWidth / self.bounds.width, maxRenderHeight / self.bounds.height)
        context.renderToLayer(spec: RenderLayerSpec(size: RenderSize(width: Int(self.bounds.width * renderScale), height: Int(self.bounds.height * renderScale))), state: RenderState.self, layer: self, commands: { [weak self] encoder, placement in
            guard let self else {
                return
            }
            
            for item in self.items {
                guard let particleBuffer = item.particleBuffer else {
                    continue
                }
                
                var itemFrame = item.frame
                itemFrame.origin.y = containerSize.height - itemFrame.maxY
                
                let particleColumnCount = Int(itemFrame.width)
                let particleRowCount = Int(itemFrame.height)
                let particleCount = particleColumnCount * particleRowCount
                
                var effectiveRect = placement.effectiveRect
                effectiveRect.origin.x += itemFrame.minX / containerSize.width * effectiveRect.width
                effectiveRect.origin.y += itemFrame.minY / containerSize.height * effectiveRect.height
                effectiveRect.size.width = itemFrame.width / containerSize.width * effectiveRect.width
                effectiveRect.size.height = itemFrame.height / containerSize.height * effectiveRect.height
                
                var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
                encoder.setVertexBytes(&rect, length: 4 * 4, index: 0)
                
                var size = SIMD2<Float>(Float(itemFrame.width), Float(itemFrame.height))
                encoder.setVertexBytes(&size, length: 4 * 2, index: 1)
                
                var particleResolution = SIMD2<UInt32>(UInt32(particleColumnCount), UInt32(particleRowCount))
                encoder.setVertexBytes(&particleResolution, length: 4 * 2, index: 2)
                
                encoder.setVertexBuffer(particleBuffer.buffer, offset: 0, index: 3)
                
                encoder.setFragmentTexture(item.texture, index: 0)
                
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: particleCount)
            }
        })
    }
}

public func ApplyDustAnimation(in window: NSWindow, frame: CGRect, image: NSImage, superview: DustLayer? = nil) -> DustLayer? {
    applyDustAnimations(in: window, superview: superview) { view in
        guard let content = window.contentView else { return false }
        return view.addItem(frame: content.convert(frame, from: nil), image: image)
    }
}

public func ApplyDustAnimations(for views: [NSView], superview: DustLayer? = nil) -> DustLayer? {
    guard let window = views.first?.window else { return nil }
    return applyDustAnimations(in: window, superview: superview) { view in
        var started = false
        for source in views where source.window === window {
            if view.addItem(frame: source.convert(source.bounds, to: window.contentView), image: source.snapshot(in: source.bounds) ?? NSImage()) {
                started = true
            }
        }
        return started
    }
}

private func applyDustAnimations(in window: NSWindow, superview: DustLayer?, add: (DustLayer) -> Bool) -> DustLayer? {
    guard DustLayer.isAvailable, let content = window.contentView, let contentLayer = content.layer else { return nil }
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
