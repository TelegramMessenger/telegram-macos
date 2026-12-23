import Foundation
import LoomAppKit
import SceneSimulation

public final class InteractiveDiamondHostedLayer: LoomPlaybackSurface {
    private let diamond = InteractiveDiamondLayer()
    private var translation = DiamondTranslation()

    public init() { super.init(layer: diamond) }

    public override func setDark(_ dark: Bool) {
        guard diamond.lightBackground == dark else { return }
        diamond.lightBackground = !dark
        diamond.setNeedsUpdate()
    }

    public override func setPlayable(_ playable: Bool) {
        if !playable, translation.cancel() { diamond.updateDrag(state: .cancelled) }
        diamond.isInHierarchy = playable
    }

    public func tap(x: Double) {
        diamond.tap(horizontalOffset: CGFloat(x) - diamond.bounds.midX)
    }

    public func drag(dx: Double, dy: Double, vx: Double, vy: Double, began: Bool, ended: Bool) {
        guard let delta = translation.delta(CGPoint(x: dx, y: dy), began: began, ended: ended) else { return }
        if began { diamond.updateDrag(state: .began) }
        diamond.updateDrag(state: ended ? .ended : .changed, translation: delta, velocity: CGPoint(x: vx, y: vy),
                           scale: min(diamond.bounds.width, diamond.bounds.height))
    }
}
