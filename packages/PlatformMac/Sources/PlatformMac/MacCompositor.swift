import AppKit
import IOSurface
import PlatformServices

final class MacCompositor: PlatformCompositor {
    var layerTargets: PlatformLayerTargets? { MacLayerTargets.shared }

    func begin(animated: Bool?) {
        CATransaction.begin()
        if let animated { CATransaction.setDisableActions(!animated) }
    }

    func afterAnimations(_ action: @escaping () -> Void) { CATransaction.setCompletionBlock(action) }
    func commit() { CATransaction.commit() }
    func flush() { CATransaction.flush() }
    func openImplicit() { CATransaction.setDisableActions(CATransaction.disableActions()) }
    func beforeCommit(_ body: @escaping () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 1999999) { _, _ in autoreleasepool(invoking: body) }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func exclude(_ rects: [CGRect], from host: PlatformHost) -> Bool {
        guard let layer = host.compositingSurface as? CALayer else { return rects.isEmpty }
        guard !rects.isEmpty else { layer.mask = nil; return true }
        let path = CGMutablePath()
        path.addRect(host.bounds)
        for rect in rects { path.addRect(rect) }
        let mask = CAShapeLayer()
        mask.frame = host.bounds
        mask.path = path
        mask.fillRule = .evenOdd
        layer.mask = mask
        return true
    }

    func setPaused(_ paused: Bool, for host: PlatformHost) {
        guard let layer = host.compositingSurface as? CALayer else { return }
        if paused {
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = now
        } else {
            let pausedAt = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedAt
        }
    }

    func makeWidgetSurface(width: Int, height: Int, pixelFormat: UInt32) -> PlatformWidgetFrameSurface? {
        IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: pixelFormat])
    }

    func makeBGRASnapshotImage(data: Data, width: Int, height: Int, bytesPerRow: Int, size: CGSize) -> AnyObject? {
        guard let provider = CGDataProvider(data: data as CFData), let space = widgetSRGBColorSpace,
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: bytesPerRow, space: space,
                                  bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: size)
    }
}

extension CALayer: @retroactive PlatformSurface {
    private var shown: CALayer { presentation() ?? self }
    public var isShown: Bool { !shown.isHidden }
    public var shownOpacity: Float { shown.opacity }
    public var fillAlpha: CGFloat { max(shown.backgroundColor?.alpha ?? 0, (self as? CAShapeLayer)?.fillColor?.alpha ?? 0) }
    public var hasContents: Bool { contents != nil }
    public var parentSurface: PlatformSurface? { superlayer }
    public var childSurfaces: [PlatformSurface] { sublayers ?? [] }

    public var isMoving: Bool {
        let moving = ["position", "transform", "bounds", "anchorPoint"]
        return (animationKeys() ?? []).contains { key in
            let path = (animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? key
            return moving.contains(where: path.hasPrefix)
        }
    }
}

public extension PlatformSurface {
    var nativeLayer: CALayer? { self as? CALayer }
}

public enum MacStillLayer {
    public static func make() -> CALayer {
        let layer = CALayer()
        layer.actions = ["contents", "bounds", "position", "frame", "sublayers"].reduce(into: [:]) { $0[$1] = NSNull() }
        return layer
    }
}

@_spi(WidgetRenderXPC)
public final class MacHostedLayers {
    fileprivate var make: ((String) -> CALayer?)?

    public init() {}

    public func attach(_ token: String, to parent: CALayer) -> PlatformSurface? {
        guard let layer = make?(token) else { return nil }
        layer.zPosition = 0
        parent.addSublayer(layer)
        return layer
    }

    public func position(_ surface: PlatformSurface, frame: CGRect, scale: CGFloat) {
        guard let layer = surface.nativeLayer else { return }
        if layer.frame != frame { layer.frame = frame }
        layer.contentsScale = scale
    }

    public func detach(_ surface: PlatformSurface) {
        surface.nativeLayer?.removeFromSuperlayer()
    }
}

@_spi(WidgetRenderXPC)
public protocol MacLayerHosting: AnyObject {
    var hostedLayers: MacHostedLayers { get }
    func layerHostingChanged(_ enabled: Bool)
}

public extension MacLayerHosting {
    var surfaceLayer: ((String) -> CALayer?)? {
        get { hostedLayers.make }
        set {
            hostedLayers.make = newValue
            layerHostingChanged(newValue != nil)
        }
    }
}

private final class MacLayerTargets: PlatformLayerTargets {
    static let shared = MacLayerTargets()
    let queue: MTLCommandQueue

    private init?() {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { return nil }
        self.queue = queue
    }

    func makeTarget(surface: AnyObject) -> PlatformLayerTarget? {
        guard let surface = surface as? IOSurface else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: surface.width, height: surface.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        guard let texture = queue.device.makeTexture(descriptor: descriptor, iosurface: surface as IOSurfaceRef, plane: 0) else { return nil }
        return MacLayerTarget(texture, queue)
    }

    func makePlaceholder() -> PlatformLayerTarget? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .private
        return queue.device.makeTexture(descriptor: descriptor).map { MacLayerTarget($0, queue) }
    }
}

private final class MacLayerTarget: PlatformLayerTarget {
    let texture: MTLTexture
    let queue: MTLCommandQueue

    init(_ texture: MTLTexture, _ queue: MTLCommandQueue) {
        self.texture = texture
        self.queue = queue
    }

    func makeRenderer(root: AnyObject) -> PlatformLayerRenderer {
        MacLayerRenderer(root: root, texture: texture, queue: queue)
    }

    func clear() -> Bool {
        guard #available(macOS 10.14, *), let buffer = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.endEncoding()
        buffer.commit()
        return true
    }

    func enqueueCompletion(readback: Bool, _ completion: @escaping () -> Void) -> Bool {
        guard #available(macOS 10.14, *), let fence = queue.makeCommandBuffer() else { return false }
        if readback, texture.storageMode == .managed {
            guard let blit = fence.makeBlitCommandEncoder() else { return false }
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        fence.addCompletedHandler { _ in completion() }
        fence.commit()
        return true
    }
}

final class MacLayerRenderer: PlatformLayerRenderer {
    private let renderer: CARenderer
    var nextFrameTime: CFTimeInterval { renderer.nextFrameTime() }

    init(root: AnyObject, texture: MTLTexture, queue: MTLCommandQueue) {
        var options: [AnyHashable: Any] = [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any]
        if #available(macOS 10.14, *) { options[kCARendererMetalCommandQueue] = queue }
        renderer = CARenderer(mtlTexture: texture, options: options)
        renderer.layer = root as? CALayer
    }

    func target(_ target: PlatformLayerTarget) {
        guard let target = target as? MacLayerTarget else { return }
        renderer.setDestination(target.texture)
    }

    func place(_ root: AnyObject, in bounds: CGRect) -> Bool {
        guard renderer.layer !== root || renderer.bounds != bounds else { return false }
        (renderer.layer, renderer.bounds) = (root as? CALayer, bounds)
        return true
    }

    func begin() -> Bool {
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        return !renderer.updateBounds().isEmpty
    }

    func end(drawing bounds: CGRect? = nil) {
        if let bounds {
            renderer.addUpdate(bounds)
            renderer.render()
        }
        renderer.endFrame()
    }
}
