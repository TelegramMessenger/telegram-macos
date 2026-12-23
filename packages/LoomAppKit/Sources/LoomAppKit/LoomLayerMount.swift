import AppKit
import LoomCore
import LoomUI
import Metal
import PlatformServices
import PlatformMac

public struct LoomTextureRegion: Equatable {
    public let texture: MTLTexture
    public let uv: SIMD4<Float>
    public var rect: CGRect
    public let preservesColors: Bool

    public init(texture: MTLTexture, uv: SIMD4<Float>, rect: CGRect, preservesColors: Bool = false) {
        self.texture = texture
        self.uv = uv
        self.rect = rect
        self.preservesColors = preservesColors
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.texture === rhs.texture && lhs.uv == rhs.uv && lhs.rect == rhs.rect && lhs.preservesColors == rhs.preservesColors
    }
}

open class LoomPlaybackSurface: LoomHostedLayer {
    public let layer: CALayer
    public var playsMedia: Bool { true }
    public init(layer: CALayer) { self.layer = layer }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        setDark(theme.isDark)
    }

    open func setDark(_ dark: Bool) {}
    open func setPlayable(_ playable: Bool) {}
}

public final class LoomLayerMount {
    static func hasChildren(_ layer: LoomHostLayer) -> Bool { layer.appKitLayer?.sublayers?.isEmpty == false }
    public let slot = LoomLayerSlot()
    private let layer: CALayer
    public var attached: Bool { slot.view.window != nil }
    public var bounds: CGRect { slot.view.bounds }
    public var frame: CGRect {
        get { slot.view.frame }
        set { slot.view.frame = newValue }
    }

    public init(layer: CALayer, frame: CGRect) {
        self.layer = layer
        slot.view.frame = frame
        slot.view.layer?.masksToBounds = false
        place(in: nil)
    }

    public func place(in container: CALayer?) {
        let parent = container ?? slot.view.layer
        guard layer.superlayer !== parent else { return }
        layer.removeFromSuperlayer()
        parent?.addSublayer(layer)
    }

    public func tint(_ color: PlatformColor, amount: CGFloat) -> SIMD4<Float> {
        guard amount > 0.001, let rgb = color.nsColor.usingColorSpace(slot.view.window?.colorSpace ?? .sRGB) else { return .zero }
        return SIMD4(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), Float(min(1, amount)))
    }

    public func interaction(accepts: @escaping (CGPoint) -> Bool, begin: @escaping (CGPoint) -> Bool,
                            move: @escaping (CGPoint, Bool) -> Bool, cancel: @escaping () -> Void,
                            zoom: @escaping (Bool, Bool, CGFloat) -> Bool) {
        slot.interaction(accepts: { [weak self] point in
            guard let view = self?.slot.view, !view.isHidden, let parent = view.superview else { return false }
            return accepts(view.convert(point, from: parent))
        }, press: { [weak self] event in
            guard let view = self?.slot.view, let window = view.window,
                  begin(view.convert(event.locationInWindow, from: nil)) else { return }
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .pressure]) {
                guard view.window === window else { break }
                if next.type == .pressure { continue }
                let ended = next.type == .leftMouseUp
                if !move(view.convert(next.locationInWindow, from: nil), ended) || ended { return }
            }
            cancel()
        }, zoom: { event in
            zoom(event.phase == .began, event.phase == .ended || event.phase == .cancelled, event.magnification)
        })
    }
}

public extension CALayer {
    func frameOnScreen(in host: PlatformHost, root: CALayer?) -> CGRect? {
        guard let window = host.hostWindow, let root else { return nil }
        return window.convertToScreen(host.rect(LoomLayerSnapshot.frame(of: self, relativeTo: root), toHost: nil))
    }

    func mountFilling(_ slot: CALayer) -> SimpleLayer {
        let container = SimpleLayer()
        container.frame = slot.bounds
        slot.addSublayer(container)
        container.addSublayer(self)
        let end = container.bounds
        position = CGPoint(x: end.minX + end.width * anchorPoint.x, y: end.minY + end.height * anchorPoint.y)
        transform = CATransform3DMakeScale(end.width / bounds.width, end.height / bounds.height, 1)
        return container
    }

    func addOpaqueSublayer(_ child: AnyObject?) {
        if let sublayer = child as? CALayer { addSublayer(sublayer) }
    }

    func insertOpaqueSublayer(_ child: AnyObject?, above sibling: AnyObject?) {
        if let sublayer = child as? CALayer, let other = sibling as? CALayer { insertSublayer(sublayer, above: other) }
    }

    func insertOpaqueSublayer(_ child: AnyObject?, below sibling: AnyObject?) {
        if let sublayer = child as? CALayer, let other = sibling as? CALayer { insertSublayer(sublayer, below: other) }
    }

    func setImage(_ image: PlatformImage?) {
        contents = image.flatMap { Platform.current.nativeImage($0) }
    }

    func setBorderColor(_ color: PlatformColor?) {
        borderColor = color?.cgColor
    }

    func setBackgroundColor(_ color: PlatformColor?) {
        backgroundColor = color?.cgColor
    }
}

public enum LoomOpaqueLayer {
    public static func setFrame(_ layer: AnyObject?, _ frame: CGRect) { (layer as? CALayer)?.frame = frame }
    public static func setBounds(_ layer: AnyObject?, _ bounds: CGRect) { (layer as? CALayer)?.bounds = bounds }
    public static func setPosition(_ layer: AnyObject?, _ position: CGPoint) { (layer as? CALayer)?.position = position }
    public static func setOpacity(_ layer: AnyObject?, _ opacity: Float) { (layer as? CALayer)?.opacity = opacity }
    public static func setHidden(_ layer: AnyObject?, _ hidden: Bool) { (layer as? CALayer)?.isHidden = hidden }
    public static func isHidden(_ layer: AnyObject?) -> Bool { (layer as? CALayer)?.isHidden ?? true }
    public static func setAffineTransform(_ layer: AnyObject?, _ transform: CGAffineTransform) { (layer as? CALayer)?.setAffineTransform(transform) }
    public static func removeFromSuperlayer(_ layer: AnyObject?) { (layer as? CALayer)?.removeFromSuperlayer() }
    public static func removeAllAnimations(_ layer: AnyObject?) { (layer as? CALayer)?.removeAllAnimations() }
    public static func removeAnimations(_ layer: AnyObject?, prefix: String) {
        guard let target = layer as? CALayer else { return }
        for key in target.animationKeys() ?? [] where key.hasPrefix(prefix) { target.removeAnimation(forKey: key) }
    }
    public static func isChild(_ child: AnyObject?, of parent: CALayer) -> Bool { (child as? CALayer)?.superlayer === parent }
    public static func runKeyframes(_ motion: Value, on layer: AnyObject?, key: String) {
        if let target = layer as? CALayer { _ = LoomHostedKeyframes.run(motion, on: target, key: key) }
    }
}
