import MetalKit
import LoomCore
import LoomUI

public final class LoomTextureEffectLayer: LoomHostedLayer {
    public typealias Frame = (width: UInt32, height: UInt32, time: Float)
    private let surface = CAMetalLayer()
    public var layer: CALayer { surface }
    public var playsMedia: Bool { true }
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let textures: [MTLTexture]
    private let frame: (Double, Double, Double, Double) -> Frame?
    private let start = ProcessInfo.processInfo.systemUptime
    private var displayLink: LoomFrameLink?
    private var size = CGSize.zero
    private var lastFrame: Frame?
    private var vertices: [Float] = [1, -1, -1, -1, -1, 1, 1, -1, -1, 1, 1, 1]

    public init?(vertex: String, fragment: String, images: [String], opacity: Float,
                 frame: @escaping (Double, Double, Double, Double) -> Frame?) {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary(),
              let loadedVertexProgram = library.makeFunction(name: vertex),
              let loadedFragmentProgram = library.makeFunction(name: fragment),
              let queue = device.makeCommandQueue() else { return nil }
        let pipelineStateDescriptor = MTLRenderPipelineDescriptor()
        pipelineStateDescriptor.vertexFunction = loadedVertexProgram
        pipelineStateDescriptor.fragmentFunction = loadedFragmentProgram
        pipelineStateDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipelineStateDescriptor.colorAttachments[0].isBlendingEnabled = true
        pipelineStateDescriptor.colorAttachments[0].rgbBlendOperation = .add
        pipelineStateDescriptor.colorAttachments[0].alphaBlendOperation = .add
        pipelineStateDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pipelineStateDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        pipelineStateDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipelineStateDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: pipelineStateDescriptor) else { return nil }
        let loader = MTKTextureLoader(device: device)
        var loaded: [MTLTexture] = []
        for image in images {
            guard let url = Bundle.main.url(forResource: image, withExtension: nil),
                  let texture = try? loader.newTexture(URL: url, options: nil) else { return nil }
            loaded.append(texture)
        }
        self.pipeline = pipeline
        self.commandQueue = queue
        self.textures = loaded
        self.frame = frame
        surface.device = device
        surface.pixelFormat = .bgra8Unorm
        surface.framebufferOnly = true
        surface.isOpaque = false
        surface.opacity = opacity
        displayLink = LoomScreenFrames.shared.link(maxFps: 0, paused: true) { [weak self] _ in self?.draw() }
    }

    deinit { displayLink?.invalidate() }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        self.size = size
        surface.contentsScale = scale.isFinite && scale > 0 ? scale : 1
        lastFrame = nil
    }

    public func setPlayable(_ playable: Bool) {
        displayLink?.isPaused = !playable
    }

    private func draw() {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard let next = frame(size.width, size.height, surface.contentsScale, elapsed) else { return }
        if let lastFrame, lastFrame == next { return }
        let dimensions = CGSize(width: CGFloat(next.width), height: CGFloat(next.height))
        if dimensions != surface.drawableSize { surface.drawableSize = dimensions }
        guard let drawable = surface.nextDrawable(), let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        let renderPassDescriptor = MTLRenderPassDescriptor()
        renderPassDescriptor.colorAttachments[0].texture = drawable.texture
        renderPassDescriptor.colorAttachments[0].storeAction = .store
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0.0)

        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }
        renderEncoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(next.width), height: Double(next.height), znear: -1, zfar: 1))
        renderEncoder.setRenderPipelineState(pipeline)
        renderEncoder.setVertexBytes(&vertices, length: 12 * MemoryLayout<Float>.stride, index: 0)
        for (index, texture) in textures.enumerated() {
            renderEncoder.setFragmentTexture(texture, index: index)
        }
        var resolution = SIMD2(next.width, next.height)
        var time = next.time
        renderEncoder.setFragmentBytes(&resolution, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 0)
        renderEncoder.setFragmentBytes(&time, length: MemoryLayout<Float>.size, index: 1)
        renderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        renderEncoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
        lastFrame = next
    }
}
