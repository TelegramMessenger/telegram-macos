import MetalKit
import PlatformMac

public protocol LoomTextureSource {
    var width: Int { get }
    var height: Int { get }
    var bitmap: CGImage { get }
    func cropped(to rect: CGRect) -> LoomTextureSource?
    func upload(to device: MTLDevice, privateStorage: Bool) -> MTLTexture?
}

extension CGImage: LoomTextureSource {
    public var bitmap: CGImage { self }
    public func cropped(to rect: CGRect) -> LoomTextureSource? { cropping(to: rect) }
    public func upload(to device: MTLDevice, privateStorage: Bool) -> MTLTexture? {
        var options: [MTKTextureLoader.Option: Any] = [.SRGB: false as NSNumber]
        if privateStorage {
            options[.textureUsage] = NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
            options[.textureStorageMode] = NSNumber(value: MTLStorageMode.private.rawValue)
        }
        return try? MTKTextureLoader(device: device).newTexture(cgImage: self, options: options)
    }
}

public final class LoomSnapshotSurface {
    public let surface = CALayer()
    private let snapshotLayer = CALayer()
    private let metalLayer = CAMetalLayer()

    public init(frame: CGRect, image: LoomTextureSource, scale: CGFloat, drawableSize: CGSize) {
        surface.frame = frame
        surface.zPosition = 10_000
        surface.masksToBounds = true
        let bounds = surface.bounds
        snapshotLayer.frame = bounds
        snapshotLayer.contents = image.bitmap
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        metalLayer.frame = bounds
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = drawableSize
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.presentsWithTransaction = false
        if #available(macOS 10.13.2, *) {
            metalLayer.maximumDrawableCount = 3
        }
        metalLayer.colorspace = image.bitmap.colorSpace
        metalLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        surface.addSublayer(snapshotLayer)
        surface.addSublayer(metalLayer)
    }


    public func attach(to host: MacSnapshotHost, resize: Bool = false) {
        if resize {
            surface.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            snapshotLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        }
        host.attachSnapshotLayer(surface)
    }

    public func hideSnapshot() { snapshotLayer.contents = nil }
    public func hideRenderer() { metalLayer.isHidden = true }

    fileprivate func submit(queue: MTLCommandQueue, encode: (MTLCommandBuffer, MTLTexture) -> Bool,
                       presented: (() -> Void)?, completed: @escaping () -> Void) {
        guard let drawable = metalLayer.nextDrawable(), let buffer = queue.makeCommandBuffer() else {
            completed()
            return
        }
        guard encode(buffer, drawable.texture) else { completed(); return }
        if let presented {
            if #available(macOS 10.15.4, *) {
                drawable.addPresentedHandler { _ in presented() }
            } else {
                buffer.addCompletedHandler { _ in presented() }
            }
        }
        buffer.addCompletedHandler { _ in completed() }
        buffer.present(drawable)
        buffer.commit()
    }

    public func fade(_ duration: TimeInterval, completion: @escaping () -> Void) {
        Platform.current.compositor.begin(animated: nil)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setCompletionBlock(completion)
        surface.opacity = 0
        Platform.current.compositor.commit()
    }

}

public final class LoomSnapshotPipeline {
    public static var available: Bool { MTLCreateSystemDefaultDevice() != nil }
    public let library: MTLLibrary
    public let queue: MTLCommandQueue
    public var device: MTLDevice { queue.device }
    private let state: MTLRenderPipelineState

    public static func blended(library: MTLLibrary, vertex: String, fragment: String,
                               destinationAlpha: MTLBlendFactor = .oneMinusSourceAlpha) -> MTLRenderPipelineState? {
        guard let vertices = library.makeFunction(name: vertex), let fragments = library.makeFunction(name: fragment) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertices
        descriptor.fragmentFunction = fragments
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = destinationAlpha
        return try? library.device.makeRenderPipelineState(descriptor: descriptor)
    }

    public init?(bundle: Bundle?, vertex: String, fragment: String) {
        guard let bundle, let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: bundle),
              let state = Self.blended(library: library, vertex: vertex, fragment: fragment) else { return nil }
        self.library = library
        self.queue = queue
        self.state = state
    }

    public func prepare(_ image: LoomTextureSource) -> LoomSnapshotDraw? {
        guard let texture = image.upload(to: device, privateStorage: true) else { return nil }
        return LoomSnapshotDraw(queue: queue, state: state, texture: texture)
    }
}

public struct LoomSnapshotDraw {
    fileprivate let queue: MTLCommandQueue
    fileprivate let state: MTLRenderPipelineState
    fileprivate let texture: MTLTexture

    public func submit(to surface: LoomSnapshotSurface, uniforms: UnsafeRawBufferPointer, instances: Int,
                       presented: (() -> Void)?, completed: @escaping () -> Void) {
        surface.submit(queue: queue, encode: { buffer, target in
            encode(buffer, target: target, uniforms: uniforms, instances: instances)
        }, presented: presented, completed: completed)
    }

    public func encode(_ buffer: MTLCommandBuffer, target: MTLTexture, uniforms: UnsafeRawBufferPointer, instances: Int) -> Bool {
        guard let bytes = uniforms.baseAddress, uniforms.count <= 4096, uniforms.count > 0,
              (1...4_194_304).contains(instances) else { return false }
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = target
        color.loadAction = .clear
        color.clearColor = MTLClearColorMake(0, 0, 0, 0)
        color.storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(state)
        encoder.setVertexBytes(bytes, length: uniforms.count, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: instances)
        encoder.endEncoding()
        return true
    }
}
