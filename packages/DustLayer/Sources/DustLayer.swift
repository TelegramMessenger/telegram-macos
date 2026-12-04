import Cocoa
import LoomNative
import MetalEngine
import MetalKit

private func isChipM2OrHigher() -> Bool {
    // Get the CPU brand string
    var size = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    
    var cpuBrand = [CChar](repeating: 0, count: size)
    sysctlbyname("machdep.cpu.brand_string", &cpuBrand, &size, nil, 0)
    
    let cpuName = String(cString: cpuBrand)
    
    // Match the chip type (e.g., "M1", "M2", "M3")
    if let chipNumber = extractChipGeneration(from: cpuName) {
        return chipNumber >= 2 // M2 or higher
    }
    
    return false // Not a valid Apple Silicon chip or below M2
}

private func extractChipGeneration(from cpuName: String) -> Int? {
    // Regular expression to extract the chip number (e.g., "M1", "M2", "M3")
    let pattern = #"M(\d+)"#
    let regex = try? NSRegularExpression(pattern: pattern)
    
    if let match = regex?.firstMatch(in: cpuName, range: NSRange(cpuName.startIndex..., in: cpuName)) {
        if let range = Range(match.range(at: 1), in: cpuName) {
            return Int(cpuName[range]) // Convert the matched chip number to Int
        }
    }
    
    return nil // No match found
}

private final class BundleMarker: NSObject {
}

private let preferredRenderScale: CGFloat = 3.0
private let maxRenderWidth: CGFloat = 8192.0
private let maxRenderHeight: CGFloat = 16384.0

private func dustLayerResourceBundle() -> Bundle? {
    let bundleName = "DustLayer_DustLayer.bundle"
    let candidates = [
        Bundle.main.resourceURL,
        Bundle(for: BundleMarker.self).resourceURL,
        Bundle.main.bundleURL
    ]
    for candidate in candidates {
        if let url = candidate?.appendingPathComponent(bundleName), let bundle = Bundle(url: url) {
            return bundle
        }
    }
    return nil
}

private var metalLibraryValue: MTLLibrary?
func metalLibrary(device: MTLDevice) -> MTLLibrary? {
    if let metalLibraryValue {
        return metalLibraryValue
    }

    guard let bundle = dustLayerResourceBundle(), let library = try? device.makeDefaultLibrary(bundle: bundle) else {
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
            guard let library = metalLibrary(device: device) else {
                return nil
            }
            guard let vertexFunction = library.makeFunction(name: "dustEffectVertex"), let fragmentFunction = library.makeFunction(name: "dustEffectFragment") else {
                return nil
            }
            
            let pipelineDescriptor = MTLRenderPipelineDescriptor()
            pipelineDescriptor.vertexFunction = vertexFunction
            pipelineDescriptor.fragmentFunction = fragmentFunction
            pipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
            pipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
            pipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
            pipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
            pipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
            pipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            pipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .one
            guard let pipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor) else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }
    
    final class DustComputeState: ComputeState {
        let computePipelineStateInitializeParticle: MTLComputePipelineState
        let computePipelineStateUpdateParticle: MTLComputePipelineState
        
        required init?(device: MTLDevice) {
            guard let library = metalLibrary(device: device) else {
                return nil
            }
            
            guard let functionDustEffectInitializeParticle = library.makeFunction(name: "dustEffectInitializeParticle") else {
                return nil
            }
            guard let computePipelineStateInitializeParticle = try? device.makeComputePipelineState(function: functionDustEffectInitializeParticle) else {
                return nil
            }
            self.computePipelineStateInitializeParticle = computePipelineStateInitializeParticle
            
            guard let functionDustEffectUpdateParticle = library.makeFunction(name: "dustEffectUpdateParticle") else {
                return nil
            }
            guard let computePipelineStateUpdateParticle = try? device.makeComputePipelineState(function: functionDustEffectUpdateParticle) else {
                return nil
            }
            
            self.computePipelineStateUpdateParticle = computePipelineStateUpdateParticle
        }
    }
    
    private var updateLink: SharedDisplayLinkDriver.Link?
    private var items: [Item] = []
    private var lastTimeStep: Double = 0.02
    
    public var animationSpeed: Float = 1.0
    
    public var becameEmpty: (() -> Void)?
    
    override public init() {
        super.init()
        
        self.isOpaque = false
        self.backgroundColor = nil
        
        self.didEnterHierarchy = { [weak self] in
            guard let self else {
                return
            }
            self.updateNeedsAnimation()
        }
        self.didExitHierarchy = { [weak self] in
            guard let self else {
                return
            }
            self.updateNeedsAnimation()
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
        let localDeltaTime: Double
        if let lastUpdateTimestamp = self.lastUpdateTimestamp {
            localDeltaTime = timestamp - lastUpdateTimestamp
        } else {
            localDeltaTime = 0.0
        }
        self.lastUpdateTimestamp = timestamp
        
        let deltaTimeValue: Double
        if localDeltaTime <= 0.001 || localDeltaTime >= 0.2 {
            deltaTimeValue = deltaTime
        } else {
            deltaTimeValue = localDeltaTime
        }
        
        self.lastTimeStep = deltaTimeValue
        
        var didRemoveItems = false
        for i in (0 ..< self.items.count).reversed() {
            self.items[i].phase += Float(deltaTimeValue) * self.animationSpeed / Float(NSView.animationDurationFactor())
            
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
                self.updateLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] deltaTime in
                    guard let self else {
                        return
                    }
                    self.updateItems(deltaTime: deltaTime)
                    self.setNeedsUpdate()
                })
                self.setNeedsUpdate()
            }
        } else {
            if self.updateLink != nil {
                self.updateLink = nil
            }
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
        
        for item in self.items {
            var itemFrame = item.frame
            itemFrame.origin.y = containerSize.height - itemFrame.maxY
            
            let particleColumnCount = Int(itemFrame.width)
            let particleRowCount = Int(itemFrame.height)
            let particleCount = particleColumnCount * particleRowCount
            
            if item.particleBuffer == nil {
                if let particleBuffer = MetalEngine.shared.sharedBuffer(spec: BufferSpec(length: particleCount * 4 * (4 + 1))) {
                    item.particleBuffer = particleBuffer
                }
            }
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
                    var timeStep: Float = Float(lastTimeStep) / Float(NSView.animationDurationFactor())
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

public class DustLayerView : View {
    fileprivate let metalLayer = DustLayer()

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        metalLayer.frame = frameRect.size.bounds
        self.layer?.addSublayer(metalLayer)
        metalLayer.isInHierarchy = true
        self.isEventLess = true
    }
    public override func layout() {
        super.layout()
        metalLayer.frame = bounds
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public func ApplyDustAnimation(for currentView: NSView) {
    _ = ApplyDustAnimations(for: [currentView])
}

public func ApplyDustAnimation(in window: NSWindow, frame: CGRect, image: NSImage, superview: DustLayerView? = nil) -> DustLayerView? {
    applyDustAnimations(in: window, superview: superview) { view in
        view.metalLayer.addItem(frame: view.convert(frame, from: nil), image: image)
    }
}

public func ApplyDustAnimations(for views: [NSView], superview: DustLayerView? = nil) -> DustLayerView? {
    guard let window = views.first?.window else { return nil }
    return applyDustAnimations(in: window, superview: superview) { view in
        var started = false
        for source in views where source.window === window {
            if view.metalLayer.addItem(frame: source.convert(source.bounds, to: view), image: source.snapshot) {
                started = true
            }
        }
        return started
    }
}

private func applyDustAnimations(in window: NSWindow, superview: DustLayerView?, add: (DustLayerView) -> Bool) -> DustLayerView? {
    guard DustLayer.isAvailable, let content = window.contentView, let contentLayer = content.layer else { return nil }
    let existing = superview.flatMap { $0.superview === content ? $0 : nil }
    let view = existing ?? DustLayerView(frame: content.bounds)
    if existing == nil {
        view.autoresizingMask = [.width, .height]
        contentLayer.addSublayer(MetalEngine.shared.rootLayer)
        content.addSubview(view)
        view.metalLayer.becameEmpty = { [weak view] in
            view?.removeFromSuperview()
        }
    }
    guard add(view) else {
        if existing == nil { view.removeFromSuperview() }
        return nil
    }
    return view
}
