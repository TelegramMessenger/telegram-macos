import Cocoa
import CoreImage
import TGUIKit

enum NewsDisplayMode: Int, CaseIterable {
    case compact
    case expanded

    static var saved: NewsDisplayMode {
        return NewsDisplayMode(rawValue: UserDefaults.standard.integer(forKey: "NewsDisplayMode")) ?? .compact
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: "NewsDisplayMode")
    }
}

struct NewsMorphVisual {
    let frame: CGRect
    let opacity: Float
    let cornerRadius: CGFloat

    init(frame: CGRect, opacity: Float, cornerRadius: CGFloat) { self.frame = frame; self.opacity = opacity; self.cornerRadius = cornerRadius }

    init(_ view: NSView, in host: NSView) {
        if let layer = view.layer, let parent = view.superview?.layer {
            let source = layer.presentation() ?? layer
            let target = host.layer?.presentation() ?? host.layer
            let frame = source.frame
            self.frame = target.map { (parent.presentation() ?? parent).convert(frame, to: $0) } ?? host.convert(view.frame, from: view.superview)
            opacity = source.opacity
            cornerRadius = source.cornerRadius
        } else {
            frame = host.convert(view.bounds, from: view)
            opacity = view.alphaValue.floatValue
            cornerRadius = 0
        }
    }
}

class NewsMorphSurface: View {
    static let blurInset: CGFloat = 24
    let effectView = View()
    let clippingView = View()
    private var canvasHeight: CGFloat = 0

    required init(frame: CGRect) {
        super.init(frame: frame)
        for view in [self, effectView, clippingView] {
            view.backgroundColor = .clear
            view.layer?.isOpaque = false
        }
        layer?.masksToBounds = false
        effectView.layer?.masksToBounds = false
        clippingView.layer?.masksToBounds = true
        addSubview(effectView)
        effectView.addSubview(clippingView)
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateSurface(canvasHeight: CGFloat, animated: Bool) {
        self.canvasHeight = max(self.canvasHeight, canvasHeight)
        let inset = Self.blurInset
        effectView.frame = CGRect(x: -inset, y: -inset, width: bounds.width + inset * 2, height: max(bounds.height, self.canvasHeight) + inset * 2)
        NewsMorphMotion.frame(clippingView, from: nil, to: CGRect(x: inset, y: inset, width: bounds.width, height: bounds.height), animated: animated)
    }

    override func layout() {
        super.layout()
        updateSurface(canvasHeight: canvasHeight, animated: false)
    }
}

enum NewsCentreAnchor {
    static func top(midpoint: CGFloat, height: CGFloat, centre: CGFloat, crosses: Bool, scale: CGFloat) -> CGFloat {
        let pixel = 1 / max(1, scale)
        var top = floor((midpoint - height / 2) / pixel) * pixel
        if crosses {
            top = min(top, floor(centre / pixel) * pixel)
            top = max(top, floor((centre - height) / pixel) * pixel + pixel)
        }
        return top
    }
}

enum NewsMorphMotion {
    static let duration: Double = 0.5
    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func spring(_ path: String, from: Any, to: Any, additive: Bool = false) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: path)
        animation.mass = 1
        animation.stiffness = 555.027
        animation.damping = 47.118
        animation.initialVelocity = 0
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.isAdditive = additive
        return animation
    }

    static func frame(_ view: NSView, from: CGRect?, to: CGRect, animated: Bool) {
        guard let layer = view.layer else { view.frame = to; return }
        let old = from ?? layer.presentation()?.frame ?? view.frame
        view.frame = to
        guard animated, !reducesMotion, old != to else { return }
        let anchor = layer.anchorPoint
        let start = CGPoint(x: old.minX + old.width * anchor.x, y: old.minY + old.height * anchor.y)
        layer.add(spring("position", from: NSValue(point: start), to: NSValue(point: layer.position)), forKey: "newsMorphPosition")
        layer.add(spring("bounds.size", from: NSValue(size: old.size), to: NSValue(size: to.size)), forKey: "newsMorphBounds")
    }

    static func alpha(_ view: NSView, from: Float? = nil, to: Float, animated: Bool, hold: Double? = nil) {
        guard let layer = view.layer else { return }
        let old = from ?? layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = to
        guard animated, !reducesMotion, old != to else { layer.removeAnimation(forKey: "newsMorphAlpha"); return }
        if let hold {
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = [old, old, to]
            animation.keyTimes = [0, NSNumber(value: hold), 1]
            animation.duration = duration
            layer.add(animation, forKey: "newsMorphAlpha")
        } else {
            layer.add(spring("opacity", from: old, to: to), forKey: "newsMorphAlpha")
        }
    }

    static func text(_ view: NSView, origin: NewsMorphVisual, target: CGPoint, scale: CGFloat, alpha: Float) {
        guard let layer = view.layer else { return }
        let size = view.bounds.size
        layer.opacity = alpha
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        let anchor = layer.anchorPoint
        let end = CGPoint(x: target.x + size.width * scale * anchor.x, y: target.y + size.height * scale * anchor.y)
        layer.position = end
        let start = CGPoint(x: origin.frame.minX + origin.frame.width * anchor.x, y: origin.frame.minY + origin.frame.height * anchor.y)
        layer.add(spring("position", from: NSValue(point: start), to: NSValue(point: end)), forKey: "newsMorphPosition")
        layer.add(spring("transform.scale", from: origin.frame.width / max(1, size.width), to: scale), forKey: "newsMorphScale")
        alphaAnimation(layer, from: origin.opacity, to: alpha)
    }

    private static func alphaAnimation(_ layer: CALayer, from: Float, to: Float) {
        layer.add(spring("opacity", from: from, to: to), forKey: "newsMorphAlpha")
    }

    static func blur(_ view: NSView, entering: Bool) {
        guard !reducesMotion, let layer = (view as? NewsMorphSurface)?.effectView.layer ?? view.layer, let blur = CIFilter(name: "CIGaussianBlur") else { return }
        layer.masksToBounds = false
        layer.isOpaque = false
        let presented = layer.presentation()?.filters?.first as? CIFilter
        let radius = presented?.value(forKey: kCIInputRadiusKey) as? CGFloat
        blur.setValue(entering ? 0 : 8, forKey: kCIInputRadiusKey)
        layer.filters = [blur]
        let animation = CABasicAnimation(keyPath: "filters.CIGaussianBlur.inputRadius")
        animation.fromValue = radius ?? (entering ? 8 : 0)
        animation.toValue = entering ? 0 : 8
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "newsMorphBlur")
    }

    static func clearBlur(_ view: NSView) {
        let layer = (view as? NewsMorphSurface)?.effectView.layer ?? view.layer
        layer?.removeAnimation(forKey: "newsMorphBlur")
        layer?.filters = nil
    }

    static func finish(on view: NSView, _ body: @escaping () -> Void) {
        guard let layer = view.layer else { body(); return }
        let marker = CABasicAnimation(keyPath: "zPosition")
        marker.fromValue = layer.zPosition
        marker.toValue = layer.zPosition
        marker.duration = duration
        marker.completion = { finished in if finished { body() } }
        layer.add(marker, forKey: "newsMorphCompletion")
    }
}

private extension CGFloat {
    var floatValue: Float { Float(self) }
}

enum NewsPictureGeometry {
    static func drawingSize(dimensions: CGSize, square: CGSize) -> CGSize? {
        guard dimensions.width > 0, dimensions.height > 0, square.width > 0, square.height > 0 else { return nil }
        let ratio = max(CGFloat(120) / 270, dimensions.width / dimensions.height)
        guard ratio <= 4 else { return nil }
        if ratio >= square.width / square.height {
            return CGSize(width: square.width + 2 * ceil(max(0, square.height * ratio - square.width) / 2), height: square.height)
        }
        return CGSize(width: square.width, height: square.height + 2 * ceil(max(0, square.width / ratio - square.height) / 2))
    }
}


enum NewsGalleryGeometry {
    static func layout(dimensions: [CGSize], columnWidth: CGFloat) -> (frames: [CGRect], size: CGSize) {
        let column = max(1, columnWidth)
        guard !dimensions.isEmpty else { return ([], .zero) }
        func aspect(_ size: CGSize) -> CGFloat { size.width > 0 && size.height > 0 ? size.width / size.height : 1 }
        if dimensions.count == 1 {
            let ratio = aspect(dimensions[0])
            let width = max(min(column, floor(270 * ratio)), min(column, 120))
            let rect = CGRect(x: 0, y: 0, width: width, height: min(270, floor(width / ratio)))
            return ([rect], rect.size)
        }
        var frames: [CGRect] = []
        var x: CGFloat = 0
        for dimensions in dimensions {
            let width = min(column, max(120, floor(270 * aspect(dimensions))))
            frames.append(CGRect(x: x, y: 0, width: width, height: 270))
            x += width + 4
        }
        return (frames, CGSize(width: x - 4, height: 270))
    }
}
