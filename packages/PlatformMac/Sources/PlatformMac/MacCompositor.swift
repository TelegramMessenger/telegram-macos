import AppKit
import PlatformServices

final class MacCompositor: PlatformCompositor {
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

public enum MacStillLayer {
    public static func make() -> CALayer {
        let layer = CALayer()
        layer.actions = ["contents", "bounds", "position", "frame", "sublayers"].reduce(into: [:]) { $0[$1] = NSNull() }
        return layer
    }
}

public final class MacLayerRenderer {
    private let renderer: CARenderer
    public var nextFrameTime: CFTimeInterval { renderer.nextFrameTime() }

    public init(root: AnyObject, texture: MTLTexture, queue: MTLCommandQueue) {
        var options: [AnyHashable: Any] = [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any]
        if #available(macOS 10.14, *) { options[kCARendererMetalCommandQueue] = queue }
        renderer = CARenderer(mtlTexture: texture, options: options)
        renderer.layer = root as? CALayer
    }

    public func target(_ texture: MTLTexture) { renderer.setDestination(texture) }

    public func place(_ root: AnyObject, in bounds: CGRect) -> Bool {
        guard renderer.layer !== root || renderer.bounds != bounds else { return false }
        (renderer.layer, renderer.bounds) = (root as? CALayer, bounds)
        return true
    }

    public func begin() -> Bool {
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        return !renderer.updateBounds().isEmpty
    }

    public func end(drawing bounds: CGRect? = nil) {
        if let bounds {
            renderer.addUpdate(bounds)
            renderer.render()
        }
        renderer.endFrame()
    }
}
