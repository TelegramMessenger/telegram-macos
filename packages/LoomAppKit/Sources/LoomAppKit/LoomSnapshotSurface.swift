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

    public func submit(to surface: LoomSnapshotSurface, uniforms: [Float], instances: Int,
                       presented: (() -> Void)?, completed: @escaping () -> Void) {
        surface.submit(queue: queue, encode: { buffer, target in
            encode(buffer, target: target, uniforms: uniforms, instances: instances)
        }, presented: presented, completed: completed)
    }

    public func encode(_ buffer: MTLCommandBuffer, target: MTLTexture, uniforms: [Float], instances: Int) -> Bool {
        guard (1...(4096 / MemoryLayout<Float>.stride)).contains(uniforms.count),
              (1...4_194_304).contains(instances) else { return false }
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = target
        color.loadAction = .clear
        color.clearColor = MTLClearColorMake(0, 0, 0, 0)
        color.storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(state)
        encoder.setVertexBytes(uniforms, length: uniforms.count * MemoryLayout<Float>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: instances)
        encoder.endEncoding()
        return true
    }
}

public final class LoomHostedSpritePipeline {
    public typealias Uniforms = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    public struct Mask {
        let texture: MTLTexture
        public let rect: CGRect
    }

    let queue: MTLCommandQueue
    private let fill: MTLRenderPipelineState
    private let sprites: MTLRenderPipelineState
    let empty: Mask

    public convenience init?(name: String) {
        guard let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else { return nil }
        self.init(library: library, name: name)
    }

    init?(library: MTLLibrary, name: String) {
        let device = library.device
        guard let queue = device.makeCommandQueue(),
              let fill = LoomSnapshotPipeline.blended(library: library, vertex: name + "FillVertex", fragment: name + "FillFragment"),
              let sprites = LoomSnapshotPipeline.blended(library: library, vertex: name + "SpriteVertex", fragment: name + "SpriteFragment"),
              let texture = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)) else { return nil }
        (self.queue, self.fill, self.sprites) = (queue, fill, sprites)
        var clear: UInt32 = 0
        texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &clear, bytesPerRow: 4)
        empty = Mask(texture: texture, rect: .zero)
    }

    public func mask(rect: CGRect, scale: CGFloat, draw: (CGContext) -> Void) -> Mask? {
        guard scale > 0, scale.isFinite, !rect.isEmpty, !rect.isInfinite else { return nil }
        let pixels = CGSize(width: ceil(rect.width * scale), height: ceil(rect.height * scale))
        let limit: ClosedRange<CGFloat> = 1...8192
        guard limit.contains(pixels.width), limit.contains(pixels.height) else { return nil }
        let width = Int(pixels.width), height = Int(pixels.height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data,
              let texture = queue.device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(context)
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        return Mask(texture: texture, rect: rect)
    }

    public func present(on background: LoomHostedMetalLayer, overlay: LoomHostedMetalLayer, mask: Mask?,
                        values: [SIMD4<Float>], instances: [Float], uniforms: Uniforms, overlayUniforms: () -> Uniforms) -> (() -> CGImage?)? {
        guard let command = queue.makeCommandBuffer(), let target = background.present(command: command, encode: { texture in
            encode(.fill(values, mask), uniforms: uniforms, target: texture, command: command)
        }) else { return nil }
        _ = overlay.present(command: command) { texture in
            encode(.sprites(instances), uniforms: overlayUniforms(), target: texture, command: command)
        }
        command.commit()
        return { self.snapshot(target) }
    }

    enum Pass {
        case fill([SIMD4<Float>], Mask?)
        case sprites([Float])
    }

    func encode(_ pass: Pass, uniforms: Uniforms, target: MTLTexture, command: MTLCommandBuffer) {
        let descriptor = MTLRenderPassDescriptor()
        let color = descriptor.colorAttachments[0]!
        color.texture = target
        color.loadAction = .clear
        color.storeAction = .store
        color.clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        defer { encoder.endEncoding() }
        var uniforms = uniforms
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        switch pass {
        case let .fill(values, mask):
            let stride = MemoryLayout<SIMD4<Float>>.stride
            guard (1...4096 / stride).contains(values.count) else { return }
            encoder.setRenderPipelineState(fill)
            encoder.setFragmentBytes(values, length: values.count * stride, index: 1)
            encoder.setFragmentTexture((mask ?? empty).texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        case let .sprites(data):
            guard !data.isEmpty, data.count.isMultiple(of: 8),
                  let buffer = queue.device.makeBuffer(bytes: data, length: data.count * MemoryLayout<Float>.stride, options: .storageModeShared) else { return }
            encoder.setRenderPipelineState(sprites)
            encoder.setVertexBuffer(buffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: data.count / 8)
        }
    }

    private func snapshot(_ source: MTLTexture) -> CGImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat, width: source.width, height: source.height, mipmapped: false)
        descriptor.storageMode = .shared
        guard let texture = queue.device.makeTexture(descriptor: descriptor), let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: source.width, height: source.height, depth: 1), to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: nil, width: texture.width, height: texture.height, bitsPerComponent: 8, bytesPerRow: texture.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info),
              let bytes = context.data else { return nil }
        texture.getBytes(bytes, bytesPerRow: context.bytesPerRow, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return context.makeImage()
    }
}

public extension LoomHostedMetalLayer {
    convenience init(sprites: LoomHostedSpritePipeline?, framebufferOnly: Bool = true, hasBackdrop: Bool = false, onResize: @escaping (CGSize) -> Void) {
        self.init(device: sprites?.queue.device, framebufferOnly: framebufferOnly, hasBackdrop: hasBackdrop, onResize: onResize)
    }
}
