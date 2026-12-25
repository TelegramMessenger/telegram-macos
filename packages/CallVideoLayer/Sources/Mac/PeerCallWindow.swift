import Foundation
import FoundationUtils
import InputDataUI
import LoomAppKit
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices

extension Window: PeerCallWindow {
    public func comeForward() {
        let fades = !isOnActiveSpace
        if fades { alphaValue = 0 }
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        if fades { animator().alphaValue = 1 }
    }

    public func mount(_ content: LoomHost) { contentView = content.appKitView }

    public func observeResize(_ changed: @escaping () -> Void) -> PlatformObservation {
        let observer = NotificationCenter.default.addObserver(forName: Window.didResizeNotification, object: self, queue: .main) { _ in changed() }
        return PlatformBlockObservation { NotificationCenter.default.removeObserver(observer) }
    }

    public func open(_ content: LoomHost, source: WindowSource?, attach: @escaping () -> Void, completion: @escaping () -> Void) -> CallWindowTransition? {
        guard let view = content.appKitView else { return nil }
        animationBehavior = .none
        return LoomWindowTransitionHost.present(CallWindowTransition.self, window: self, content: view, source: source as? LoomWindowSource, cornerRadius: CallWindowTransition.windowCornerRadius, attach: attach, completion: completion)
    }

    public func fold(_ content: LoomHost, source: WindowSource?, completion: @escaping () -> Void) {
        guard let view = content.appKitView else { return }
        LoomWindowTransitionHost.dismiss(CallWindowTransition.self, window: self, content: view, source: source as? LoomWindowSource, cornerRadius: CallWindowTransition.windowCornerRadius, completion: completion)
    }
}

public func screenCallWindow(_ rect: CGRect, minimum: CGSize, name: String, appearance: PlatformAppearance) -> CallWindow {
    Hosts.current.callWindow(rect, minimum: minimum, name: name, appearance: appearance)
}

public func peerCallWindow(_ size: CGSize) -> PeerCallWindow {
    let screen = Platform.current.screens.main ?? Platform.current.screens.primary
    let frame = CallWindowGeometry.centred(size, in: screen?.visibleFrame ?? CGRect(origin: .zero, size: size)) { floorToScreenPixels($0) }
    let window = Window(contentRect: frame, styleMask: [.fullSizeContentView, .borderless, .resizable, .miniaturizable, .titled, .closable], backing: .buffered, defer: true, screen: screen?.nativeScreen)
    window.minSize = size
    window.isOpaque = true
    window.backgroundColor = .black
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    return window
}
