import AppKit
import LoomCore
import LoomUI

public typealias LayerGlide = (begin: CFTimeInterval, duration: CFTimeInterval, isAdditive: Bool, offsets: [CGFloat], times: [Double])

public extension LoomView {
    func dropAppearAnimations() {
        layer?.dropAppearAnimations()
        var pending = subviews
        while let view = pending.popLast() {
            if let layer = view.layer, !NSStringFromClass(type(of: view)).hasPrefix("NS") { layer.dropAppearAnimations() }
            pending += view.subviews
        }
    }
}

public extension CALayer {
    fileprivate func dropAppearAnimations() {
        for key in animationKeys() ?? [] {
            guard let animation = animation(forKey: key), animation.isRemovedOnCompletion, animation.delegate == nil, animation.repeatCount == 0,
                  animation.repeatDuration == 0, !animation.autoreverses else { continue }
            removeAnimation(forKey: key)
        }
        for sublayer in sublayers ?? [] where !(sublayer.delegate is NSResponder) { sublayer.dropAppearAnimations() }
    }

    var glide: LayerGlide? {
        guard let animation = animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation, animation.calculationMode == .discrete,
              let offsets = animation.values?.compactMap({ ($0 as? NSValue)?.pointValue.y }), let times = animation.keyTimes?.map(\.doubleValue),
              !offsets.isEmpty, times.count >= offsets.count else { return nil }
        return (animation.beginTime, animation.duration, animation.isAdditive, offsets, times)
    }

    func dropStaleMoves() {
        let goals: [String: NSObject] = ["position": NSValue(point: position), "bounds": NSValue(rect: bounds), "bounds.size.height": NSNumber(value: Double(bounds.height))]
        for (key, goal) in goals {
            if let move = animation(forKey: key) as? CABasicAnimation, !move.isAdditive, let end = move.toValue as? NSObject, !end.isEqual(goal) { removeAnimation(forKey: key) }
        }
    }
}

public final class LoomHostedMetalLayer: LoomHostedLayer {
    public let layer: CALayer
    private let metal = CAMetalLayer()
    private let onResize: (CGSize) -> Void

    public init(device: MTLDevice?, framebufferOnly: Bool = true, hasBackdrop: Bool = false, onResize: @escaping (CGSize) -> Void = { _ in }) {
        self.onResize = onResize
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.framebufferOnly = framebufferOnly
        let actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "frame", "contents", "contentsScale", "opacity", "hidden"].map { ($0, NSNull() as CAAction) })
        metal.actions = actions
        if hasBackdrop {
            let host = CALayer()
            host.actions = actions
            host.addSublayer(metal)
            layer = host
        } else {
            layer = metal
        }
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        onResize(size)
    }

    public var boundsSize: CGSize { metal.bounds.size }

    public func updateDrawableSize(scale: CGFloat) {
        withoutLayerActions {
            if metal !== layer { metal.frame = layer.bounds }
            metal.contentsScale = scale
            metal.drawableSize = CGSize(width: metal.bounds.width * scale, height: metal.bounds.height * scale)
        }
    }

    public func setOpacity(_ value: Float) {
        withoutLayerActions { metal.opacity = value }
    }

    public func setHidden(_ hidden: Bool) {
        withoutLayerActions { metal.isHidden = hidden }
    }

    public func setBackdropImage(_ image: CGImage, scale: CGFloat) {
        withoutLayerActions {
            layer.contents = image
            layer.contentsGravity = .resize
            layer.contentsScale = scale
        }
    }

    public func fadeOut(duration: Double, key: String, reduceMotion: Bool) {
        let opacity = metal.presentation()?.opacity ?? metal.opacity
        guard opacity > 0, !reduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 0
        fade.duration = duration
        metal.add(fade, forKey: key)
    }

    public func cancelFade(key: String) {
        metal.removeAnimation(forKey: key)
    }

    public func convert(_ point: CGPoint, to other: LoomHostedMetalLayer) -> CGPoint {
        layer.convert(point, to: other.metal)
    }

    public func present(command: MTLCommandBuffer, encode: (MTLTexture) -> Void) -> MTLTexture? {
        withoutLayerActions {
            guard let drawable = metal.nextDrawable() else { return nil }
            encode(drawable.texture)
            command.present(drawable)
            return drawable.texture
        }
    }
}

public final class LoomHostedImageLayer: LoomHostedLayer {
    public let layer = CALayer()
    private let onResize: (CGSize) -> Void

    public init(onResize: @escaping (CGSize) -> Void = { _ in }) {
        self.onResize = onResize
        layer.contentsGravity = .resizeAspect
        layer.actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "frame", "contents", "contentsScale", "opacity", "hidden"].map { ($0, NSNull() as CAAction) })
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        onResize(size)
    }

    public func setImage(_ image: CGImage?, scale: CGFloat) {
        withoutLayerActions {
            layer.contentsScale = scale
            layer.contents = image
        }
    }
}
