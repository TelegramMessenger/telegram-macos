import Foundation
import LoomCore
import LoomUI
import PlatformServices

public final class CallWindowSource {
    private enum Anchor {
        case control
        case element(String)
        case point(CGPoint)
    }

    private weak var host: PlatformHost?
    private let anchor: Anchor

    private init(_ host: PlatformHost, _ anchor: Anchor) {
        self.host = host
        self.anchor = anchor
    }

    public static func underCursor() -> CallWindowSource? {
        let application = Platform.current.application
        guard application.isActive, let hit = application.windowHit(at: Platform.current.input.mouseLocation),
              let window = hit.window as? PlatformWindow, application.windowState(window).isOrderedIn else { return nil }
        return at(hit.point, in: window)
    }

    static func at(_ point: CGPoint, in window: PlatformWindow) -> CallWindowSource? {
        guard let hit = window.frameHost(at: point) else { return nil }
        for host in sequence(first: hit, next: { $0.parentHost }).prefix(while: { $0.parentHost != nil }) {
            if let source = (host as? LoomView).flatMap({ element(in: $0, at: host.point(point, fromHost: nil)) }) { return source }
            if host is LoomAttributedText || host is PlatformControlHost, CallWindowGeometry.fits(host.bounds.size) { return CallWindowSource(host, .control) }
        }
        return CallWindowSource(hit, .point(hit.point(point, fromHost: nil)))
    }

    private static func element(in view: LoomView, at point: CGPoint) -> CallWindowSource? {
        guard let element = view.interactiveElement(at: point), !element.style.id.isEmpty, CallWindowGeometry.fits(view.rect(of: element).size) else { return nil }
        return CallWindowSource(view, .element(element.style.id))
    }

    private var element: (view: LoomView, element: Element)? {
        guard case let .element(id) = anchor, let view = host as? LoomView else { return nil }
        return view.element(id: id).map { (view, $0) }
    }

    var rect: CGRect? {
        switch anchor {
        case .control: return host?.bounds
        case .element: return element.map { $0.view.rect(of: $0.element) }
        case let .point(point): return CGRect(origin: point, size: .zero)
        }
    }

    var window: PlatformWindow? { host?.hostWindow }

    public var screenRect: CGRect? {
        guard let host, let window, let rect, window.isExposed, !host.isConcealed, !host.exposedBounds.isEmpty else { return nil }
        let state = Platform.current.application.windowState(window)
        guard !state.isMinimized, !state.isOnOtherSpace, !state.isFullScreen else { return nil }
        return window.convertToScreen(host.rect(rect, toHost: nil))
    }

    func snapshot(maximumPointSize: CGFloat) -> LoomPixelImage? {
        switch anchor {
        case .control: return (host as? LoomHost).flatMap { LoomSnapshotImages.capture($0, maximumPointSize: maximumPointSize) }
        case let .element(id): return (host as? LoomView)?.snapshot(id: id)
        case .point: return nil
        }
    }

    var keyframeTarget: LoomKeyframeTarget? {
        switch anchor {
        case .control: return host as? LoomKeyframeTarget
        case .element: return element?.element.renderObject as? LoomKeyframeTarget
        case .point: return nil
        }
    }
}
