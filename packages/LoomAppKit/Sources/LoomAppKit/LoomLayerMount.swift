import AppKit
import LoomCore
import LoomUI
import PlatformServices
import PlatformMac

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

    public init(layer: LoomHostLayer, frame: CGRect) {
        self.layer = layer.appKitLayer ?? SimpleLayer()
        slot.view.frame = frame
        slot.view.layer?.masksToBounds = false
        place(in: nil)
    }

    public func place(in container: LoomHostLayer?) {
        let parent = container?.appKitLayer ?? slot.view.layer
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
}
