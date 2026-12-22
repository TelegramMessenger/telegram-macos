import AppKit
import PlatformServices

@discardableResult
public func withoutLayerActions<Result>(unless animated: Bool = false, _ body: () -> Result) -> Result {
    Platform.current.compositor.begin(animated: animated)
    defer { Platform.current.compositor.commit() }
    return body()
}

public enum LayerBatch {
    public static func begin(actions: Bool = true) {
        CATransaction.begin()
        if !actions { CATransaction.setDisableActions(true) }
    }

    public static func commit() { CATransaction.commit() }
    public static func joinFrame() { CATransaction.setDisableActions(CATransaction.disableActions()) }
}

public extension CALayer {
    func dropStaleMoves() {
        let goals: [String: NSObject] = ["position": NSValue(point: position), "bounds": NSValue(rect: bounds), "bounds.size.height": NSNumber(value: Double(bounds.height))]
        for (key, goal) in goals {
            if let move = animation(forKey: key) as? CABasicAnimation, !move.isAdditive, let end = move.toValue as? NSObject, !end.isEqual(goal) { removeAnimation(forKey: key) }
        }
    }
}
