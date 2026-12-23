import Foundation; import PlatformServices
import LoomUI

final class AIFloatingContextDropController {
    var onDetach: (() -> Void)?
    var onDockedWindowMoved: ((LoomHostWindow) -> Void)?
    private var attachedTarget: AssistantDropTarget?
    private var windowObservers: [NSObjectProtocol] = []

    deinit {
        removeWindowObservers()
    }

    func attachDirectly(_ target: AssistantDropTarget) {
        removeWindowObservers()
        attachedTarget = target
        if let window = target.window {
            observe(window)
        }
    }

    func undockKeepingContext() {
        removeWindowObservers()
    }

    func detach() {
        removeWindowObservers()
        guard attachedTarget != nil else { return }
        attachedTarget = nil
        onDetach?()
    }

    static func dockedBubbleCenter(for windowFrame: NSRect, in overlayBounds: NSRect, bubbleSize: NSSize, margin: CGFloat = 18) -> CGPoint {
        let halfW = bubbleSize.width / 2
        let halfH = bubbleSize.height / 2
        let desiredX = windowFrame.maxX - margin - halfW
        let desiredY = windowFrame.minY + margin + halfH + 22
        let minX = overlayBounds.minX + margin + halfW
        let maxX = max(minX, overlayBounds.maxX - margin - halfW)
        let minY = overlayBounds.minY + margin + halfH
        let maxY = max(minY, overlayBounds.maxY - margin - halfH)
        return CGPoint(
            x: min(max(desiredX, minX), maxX),
            y: min(max(desiredY, minY), maxY)
        )
    }

    private func observe(_ window: LoomHostWindow) {
        let center = NotificationCenter.default
        let changes = [Platform.current.application.notification(.windowDidMove), Platform.current.application.notification(.windowDidResize)].map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                guard let self, let window else { return }
                self.onDockedWindowMoved?(window)
            }
        }
        let close = center.addObserver(forName: Platform.current.application.notification(.windowWillClose), object: window, queue: .main) { [weak self] _ in
            self?.detach()
        }
        windowObservers = changes + [close]
    }

    private func removeWindowObservers() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
    }
}
