import AppKit

public enum MacGlassTransition {
    case immediate
    case animated(duration: Double, curve: CAMediaTimingFunctionName)

    var isAnimated: Bool {
        if case .animated = self { return true }
        return false
    }

    func apply(_ change: (Bool) -> Void) {
        switch self {
        case .immediate:
            change(false)
        case let .animated(duration, curve):
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: curve)
                context.allowsImplicitAnimation = true
                change(true)
            }
        }
    }
}
