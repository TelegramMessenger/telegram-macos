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

    public func submit(queue: MTLCommandQueue, encode: (MTLCommandBuffer, MTLTexture) -> Void,
                       presented: (() -> Void)?, completed: @escaping () -> Void) {
        guard let drawable = metalLayer.nextDrawable(), let buffer = queue.makeCommandBuffer() else {
            completed()
            return
        }
        encode(buffer, drawable.texture)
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
