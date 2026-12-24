import AppKit
import PlatformServices
import PlatformMac
import LoomCore
import LoomUI

public protocol LoomWindowFlight: AnyObject {
    static var document: Document? { get }
    static func fits(_ size: CGSize) -> Bool
    static func local(_ rect: CGRect, in screen: CGRect) -> [Double]
    static func hex(_ color: PlatformColor) -> String
    static func begin(animate: (@escaping () -> Void) -> Void, cancel: @escaping () -> Void, completion: @escaping () -> Void) -> Self?
    static func dismiss(animate: (@escaping () -> Void) -> Void, follow: () -> Void, hide: () -> Void, completion: @escaping () -> Void)
}

public final class LoomWindowSource {
    private enum Anchor {
        case control
        case element(String)
        case point(NSPoint)
    }

    private weak var sourceView: NSView?
    private let anchor: Anchor

    private init(_ view: NSView, _ anchor: Anchor) {
        self.sourceView = view
        self.anchor = anchor
    }

    public static func underCursor(fits: (CGSize) -> Bool) -> LoomWindowSource? {
        guard Platform.current.application.isActive else {
            return nil
        }
        guard let hit = Platform.current.application.windowHit(at: Platform.current.input.mouseLocation),
              let window = hit.window as? NSWindow, Platform.current.application.windowState(window).isOrderedIn else {
            return nil
        }
        return at(hit.point, in: window, fits: fits)
    }

    public static func at(_ point: NSPoint, in window: NSWindow, fits: (CGSize) -> Bool) -> LoomWindowSource? {
        guard let root = window.contentView?.superview, let hit = root.hitTest(point), hit !== root else {
            return nil
        }
        for view in sequence(first: hit, next: { $0.superview }).prefix(while: { $0 !== root }) {
            if let source = (view as? LoomView).flatMap({ element(in: $0, at: point, fits: fits) }) {
                return source
            }
            if view is LoomAttributedText || view is NSControl, fits(view.bounds.size) {
                return LoomWindowSource(view, .control)
            }
        }
        return LoomWindowSource(hit, .point(hit.convert(point, from: nil)))
    }

    private static func element(in view: LoomView, at point: NSPoint, fits: (CGSize) -> Bool) -> LoomWindowSource? {
        guard let element = view.interactiveElement(at: view.convert(point, from: nil)), !element.style.id.isEmpty, fits(view.rect(of: element).size) else {
            return nil
        }
        return LoomWindowSource(view, .element(element.style.id))
    }

    private var element: (view: LoomView, element: Element)? {
        guard case let .element(id) = anchor, let view = sourceView as? LoomView else {
            return nil
        }
        return view.element(id: id).map { (view, $0) }
    }

    public var rect: NSRect? {
        switch anchor {
        case .control:
            return sourceView?.bounds
        case .element:
            return element.map { $0.view.rect(of: $0.element) }
        case let .point(point):
            return NSRect(origin: point, size: .zero)
        }
    }

    public var screenRect: NSRect? {
        guard let view = sourceView, let window = view.window, let rect else { return nil }
        let state = Platform.current.application.windowState(window)
        guard state.isVisible, !state.isMinimized, state.isOrderedIn, window.isOnActiveSpace,
              !window.styleMask.contains(.fullScreen),
              !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty else { return nil }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    fileprivate var window: NSWindow? {
        return sourceView?.window
    }

    public func snapshot(maximumPointSize: CGFloat) -> CGImage? {
        switch anchor {
        case .control:
            return sourceView.flatMap { LoomSnapshotImages.capture($0, maximumPointSize: maximumPointSize) }
        case let .element(id):
            return (sourceView as? LoomView)?.snapshot(id: id)
        case .point:
            return nil
        }
    }

    fileprivate func follow(_ id: String, of overlay: LoomOverlayWindow) {
        switch anchor {
        case .control:
            if let sourceView { overlay.mirror(id, onto: sourceView) }
        case .element:
            if let target = element?.element.renderObject as? LoomKeyframeTarget { overlay.mirror(id, onto: target) }
        case .point:
            break
        }
    }
}

public enum LoomWindowTransitionHost {
    private static let snapshotMaxSide: CGFloat = 72

    private static func make<Flight: LoomWindowFlight>(_ flight: Flight.Type, window: NSWindow, source: LoomWindowSource?, rect: NSRect?, opening: Bool, cornerRadius: CGFloat) -> LoomOverlayWindow? {
        let frame = window.frame
        guard !LoomOverlayWindow.reducesMotion(), let document = Flight.document, let screenFrame = LoomOverlayWindow.screenFrame(spanning: [rect ?? frame, frame], margin: 100) else {
            return nil
        }
        func local(_ rect: NSRect) -> Value {
            .list(Flight.local(rect, in: screenFrame).map { .double($0) })
        }
        let images = LoomSnapshotImages()
        let snapshot = opening ? source?.snapshot(maximumPointSize: snapshotMaxSide) : nil
        images.set(snapshot, for: "source")
        let state: [String: Value] = [
            "opening": .bool(opening),
            "source": rect.map(local) ?? .null,
            "frame": local(frame),
            "content": local(window.contentRect(forFrameRect: frame)),
            "cornerRadius": .double(Double(cornerRadius)),
            "background": .string(Flight.hex(PlatformColor(window.backgroundColor))),
            "snapshot": .bool(snapshot != nil)
        ]
        let overlay = LoomOverlayWindow(document: document, screenFrame: screenFrame, level: window.level, initialState: state, images: images)
        overlay.window.appearance = window.appearance
        return overlay
    }

    @discardableResult
    public static func present<Flight: LoomWindowFlight>(_ flight: Flight.Type, window: NSWindow, content: NSView, source: LoomWindowSource?, cornerRadius: CGFloat, attach: @escaping () -> Void, completion: (() -> Void)? = nil) -> Flight? {
        if content.window === window {
            if window.isVisible {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            } else {
                LoomWindowPop.show(window, content: content)
            }
            completion?()
            return nil
        }
        let sourceRect = source?.screenRect
        let source = sourceRect != nil ? source : nil
        guard let overlay = make(flight, window: window, source: source, rect: sourceRect, opening: true, cornerRadius: cornerRadius) else {
            content.removeFromSuperview()
            attach()
            LoomWindowPop.show(window, content: content)
            completion?()
            return nil
        }
        source?.window?.disableScreenUpdatesUntilFlush()
        overlay.show(above: nil, takesKey: true)
        let transition = Flight.begin(animate: { done in
            overlay.borrow(content, into: "content", completion: done)
        }, cancel: {
            overlay.release(content)
            overlay.close()
        }) {
            window.disableScreenUpdatesUntilFlush()
            overlay.release(content)
            attach()
            if content.window === window {
                window.alphaValue = 1
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                LoomWindowPop.fadeInTitlebar(of: window)
            }
            overlay.finish()
            completion?()
        }
        if transition != nil { source?.follow("sourceControl", of: overlay) }
        return transition
    }

    public static func dismiss<Flight: LoomWindowFlight>(_ flight: Flight.Type, window: NSWindow, content: NSView, source: LoomWindowSource?, cornerRadius: CGFloat, completion: (() -> Void)? = nil) {
        LoomOverlayWindow.beforeNextWait {
            collapse(flight, window: window, content: content, source: source, cornerRadius: cornerRadius, completion: completion)
        }
    }

    private static func collapse<Flight: LoomWindowFlight>(_ flight: Flight.Type, window: NSWindow, content: NSView, source: LoomWindowSource?, cornerRadius: CGFloat, completion: (() -> Void)?) {
        guard window.isVisible else {
            window.orderOut(nil)
            completion?()
            return
        }
        guard let source, let rect = source.screenRect, let overlay = make(flight, window: window, source: source, rect: rect, opening: false, cornerRadius: cornerRadius) else {
            LoomWindowPop.hide(window, content: content, completion: completion)
            return
        }
        overlay.show(above: window)
        Flight.dismiss(animate: { done in
            overlay.borrow(content, into: "content", completion: done)
        }, follow: {
            source.follow("sourceControl", of: overlay)
        }, hide: {
            window.orderOut(nil)
        }) {
            overlay.release(content)
            overlay.finish()
            completion?()
        }
    }
}
