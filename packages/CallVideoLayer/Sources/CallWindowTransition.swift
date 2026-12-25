import PlatformServices
import Foundation
import LoomCore
import LoomUI
import InputDataUI
#if canImport(AppKit)
import FoundationUtils
import LoomAppKit
#else
import CallVideoCore
import LoomSignalBridge
#endif

extension CallWindowTransition: LoomWindowFlight {
    public static let document = try? LoomScreenSource.bundled(id: "call.window.transition", bundle: .module).bundledDocument()

    public static var windowCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 16
        } else {
            return 10
        }
    }

    public static func fits(_ size: CGSize) -> Bool { CallWindowGeometry.fits(size) }

    public static func local(_ rect: CGRect, in screen: CGRect) -> [Double] { CallWindowGeometry.local(rect, in: screen) }

    public static func hex(_ color: PlatformColor) -> String {
        let rgb = color.sRGB
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return "#" + components.map { String(format: "%02x", $0) }.joined()
    }
}

public protocol PeerCallWindow: CallWindow {
    var minSize: CGSize { get set }
    func comeForward()
    func mount(_ content: LoomHost)
    func observeResize(_ changed: @escaping () -> Void) -> PlatformObservation
    func open(_ content: LoomHost, source: WindowSource?, attach: @escaping () -> Void, completion: @escaping () -> Void) -> CallWindowTransition?
    func fold(_ content: LoomHost, source: WindowSource?, completion: @escaping () -> Void)
}

#if canImport(AppKit)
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
    let visible = screen?.visibleFrame ?? CGRect(origin: .zero, size: size)
    let origin = CGPoint(x: floorToScreenPixels(visible.minX + (visible.width - size.width) / 2), y: floorToScreenPixels(visible.minY + (visible.height - size.height) / 2))
    let window = Window(contentRect: CGRect(origin: origin, size: size), styleMask: [.fullSizeContentView, .borderless, .resizable, .miniaturizable, .titled, .closable], backing: .buffered, defer: true, screen: screen?.nativeScreen)
    window.minSize = size
    window.isOpaque = true
    window.backgroundColor = .black
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    return window
}
#endif
