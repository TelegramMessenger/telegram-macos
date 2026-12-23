import SceneSimulation
import MetalEngine
import Foundation
import LoomAppKit

func sceneEffectsResourceBundle() -> Bundle? {
    for candidate in [Bundle.main.resourceURL, Bundle(for: DustLayer.self).resourceURL, Bundle.main.bundleURL] {
        if let url = candidate?.appendingPathComponent("SceneEffects_SceneEffects.bundle"), let bundle = Bundle(url: url) {
            return bundle
        }
    }
    return nil
}

enum DustShaders: LoomParticleProgram {
    static let bundle = sceneEffectsResourceBundle()
    static let initialize = "dustEffectInitializeParticle"
    static let update = "dustEffectUpdateParticle"
    static let vertex = "dustEffectVertex"
    static let fragment = "dustEffectFragment"
}

public final class DustLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    public static let isAvailable = LoomAppleSilicon.generation >= 2 && DustShaders.available
    public var internalData: MetalEngineSubjectInternalData?

    private final class Resources: LoomParticleTexture {
        var particleBuffer: SharedBuffer?
    }

    private final class RenderState: LoomParticleRender<DustShaders>, RenderToLayerState {}
    final class DustComputeState: LoomParticleCompute<DustShaders>, ComputeState {}

    private var updateLink: LoomFrameLink?
    private var batch = DustBatch<Resources>()
    public var animationSpeed: Float = 1
    public var becameEmpty: (() -> Void)?

    override public init() {
        super.init()
        isOpaque = false
        backgroundColor = nil
        didEnterHierarchy = { [weak self] in self?.updateNeedsAnimation() }
        didExitHierarchy = { [weak self] in self?.updateNeedsAnimation() }
    }

    override public init(layer: Any) { super.init(layer: layer) }
    required public convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateItems(deltaTime: Double) {
        let emptied = batch.advance(now: ProcessInfo.processInfo.systemUptime, fallback: deltaTime,
                                    speed: animationSpeed, reduced: Platform.current.accessibility.reduceMotion)
        updateNeedsAnimation()
        if emptied { becameEmpty?() }
    }

    private func updateNeedsAnimation() {
        guard !batch.items.isEmpty, isInHierarchy else {
            updateLink = nil
            batch.pause()
            return
        }
        guard updateLink == nil else { return }
        updateLink = LoomScreenFrames.shared.link(maxFps: 0, { [weak self] deltaTime in
            self?.updateItems(deltaTime: deltaTime)
            self?.setNeedsUpdate()
        })
        setNeedsUpdate()
    }

    @discardableResult
    public func addItem(frame: CGRect, image: LoomTextureSource) -> Bool {
        guard Self.isAvailable, batch.add(frame: frame, reduced: Platform.current.accessibility.reduceMotion,
                                          resource: { Resources(image: image, device: MetalEngine.shared.device) }) else { return false }
        updateNeedsAnimation()
        setNeedsUpdate()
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
                item.resource.advance(computeEncoder, state: state, buffer: particleBuffer.buffer,
                                      groupWidth: DustAllocation.groupWidth, groups: item.allocation.groups,
                                      resolution: item.allocation.resolution, phase: item.phase, step: lastTimeStep)
            }
            computeEncoder.endEncoding()
        })
        context.renderToLayer(spec: RenderLayerSpec(size: RenderSize(width: surface.width, height: surface.height)), state: RenderState.self, layer: self, commands: { [weak self] encoder, placement in
            guard let self else { return }
            for item in self.batch.items {
                guard let particleBuffer = item.resource.particleBuffer else { continue }
                guard let rect = surface.rect(for: item.frame, in: placement.effectiveRect) else { continue }
                item.resource.draw(encoder, buffer: particleBuffer.buffer, rect: rect,
                                   size: item.frame.size, resolution: item.allocation.resolution)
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
