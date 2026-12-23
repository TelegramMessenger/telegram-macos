import AppKit
import PlatformServices

final class MacCompositor: PlatformCompositor {
    func begin(animated: Bool?) {
        CATransaction.begin()
        if let animated { CATransaction.setDisableActions(!animated) }
    }

    func afterAnimations(_ action: @escaping () -> Void) { CATransaction.setCompletionBlock(action) }
    func commit() { CATransaction.commit() }
    func flush() { CATransaction.flush() }
    func openImplicit() { CATransaction.setDisableActions(CATransaction.disableActions()) }
}
