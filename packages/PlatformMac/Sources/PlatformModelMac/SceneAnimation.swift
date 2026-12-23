import QuartzCore
import SceneKit

public struct SceneAnimation {
    private let animation: CAAnimation

    public init(_ animation: SCNAnimation) { self.animation = CAAnimation(scnAnimation: animation) }

    private init(member: CAAnimation) { animation = member }

    public var duration: TimeInterval { animation.duration }
    public var members: [SceneAnimation]? { (animation as? CAAnimationGroup).map { ($0.animations ?? []).map(SceneAnimation.init(member:)) } }
    public var keyPath: String? { (animation as? CAPropertyAnimation)?.keyPath }

    public func samples(maximum: Int) -> [(fraction: Float, value: Any)]? {
        if let keyframes = animation as? CAKeyframeAnimation {
            let values = keyframes.values ?? [], times = keyframes.keyTimes ?? []
            guard values.count <= maximum else { return nil }
            return values.enumerated().map { index, value in
                (index < times.count ? times[index].floatValue : values.count > 1 ? Float(index) / Float(values.count - 1) : 0, value)
            }
        }
        let ends = animation as? CABasicAnimation
        let samples = [(Float(0), ends?.fromValue), (1, ends?.toValue)].compactMap { fraction, value in value.map { (fraction: fraction, value: $0) } }
        return samples.count <= maximum ? samples : nil
    }
}
