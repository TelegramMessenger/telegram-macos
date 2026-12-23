import Foundation
import LoomCore
import LoomUI

public final class InteractiveDiamondHostedLayer: LoomLayerProvider {
    private let diamond = InteractiveDiamondLayer()
    private var dragTranslation: CGPoint = .zero

    public init() {}

    public var nativeContent: LoomHostLayer { diamond }
    public var playsMedia: Bool { true }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard diamond.lightBackground == theme.isDark else { return }
        diamond.lightBackground = !theme.isDark
        diamond.setNeedsUpdate()
    }

    public func setPlayable(_ playable: Bool) {
        diamond.isInHierarchy = playable
    }

    public func tap(x: Double) {
        diamond.tap(horizontalOffset: CGFloat(x) - diamond.bounds.midX)
    }

    public func drag(dx: Double, dy: Double, vx: Double, vy: Double, began: Bool, ended: Bool) {
        let point = CGPoint(x: dx, y: dy)
        let velocity = CGPoint(x: vx, y: vy)
        if began {
            dragTranslation = .zero
            diamond.pan(state: .began, translation: .zero, velocity: .zero)
        }
        let previous = dragTranslation
        dragTranslation = point
        diamond.pan(state: ended ? .ended : .changed, translation: CGPoint(x: point.x - previous.x, y: point.y - previous.y), velocity: velocity)
    }
}
