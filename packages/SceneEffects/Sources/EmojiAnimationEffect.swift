import Foundation
import LottiePlayer
import LoomUI
import TelegramContext

public final class EmojiAnimationEffect {
    public enum Source {
        case builtin(LottieAnimation)
        case custom(CustomReactionEffect)
    }

    public let animationSize: NSSize
    private let host: CustomReactionEffect

    public var view: any LoomPageView {
        return host.view
    }

    public init?(context: any AccountContextProtocol, animation: Source, animationSize: NSSize, animationPoint: CGPoint, frameRect: NSRect) {
        let box = CGRect(origin: animationPoint, size: animationSize)
        switch animation {
        case let .builtin(animation):
            guard let host = CustomReactionEffect(frame: frameRect, context: context, animation: animation, box: box) else {
                return nil
            }
            self.host = host
        case let .custom(effect):
            effect.place(box)
            effect.view.frame = frameRect
            self.host = effect
        }
        self.animationSize = animationSize
    }

    public func animateContentScale(from: CGFloat, to: CGFloat, duration: Double, spring: Bool = false, completion: ((Bool) -> Void)? = nil) {
        host.zoom(from: from, to: to, duration: duration, spring: spring, completion: completion)
    }

    public func leave(animated: Bool) { host.leave(animated: animated) }

    public func updatePoint(_ point: NSPoint) {
        host.place(CGRect(origin: point, size: animationSize))
    }
}
