import Cocoa
import LoomAppKit; import FoundationUtils
import LoomCore
import LoomUI
import InputDataUI

public final class CallWindowSource {
    private enum Anchor {
        case control
        case element(String)
        case point(NSPoint)
    }

    private static let maxControlSize = NSMakeSize(200, 120)

    private weak var sourceView: NSView?
    private let anchor: Anchor

    private init(_ view: NSView, _ anchor: Anchor) {
        self.sourceView = view
        self.anchor = anchor
    }

    public static func underCursor() -> CallWindowSource? {
        guard Platform.current.application.isActive else {
            return nil
        }
        let location = Platform.current.input.mouseLocation
        let windowNumber = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
        guard let window = NSApp.window(withWindowNumber: windowNumber), window.isVisible else {
            return nil
        }
        return at(window.convertPoint(fromScreen: location), in: window)
    }

    static func at(_ point: NSPoint, in window: NSWindow) -> CallWindowSource? {
        guard let root = window.contentView?.superview, let hit = root.hitTest(point), hit !== root else {
            return nil
        }
        for view in sequence(first: hit, next: { $0.superview }).prefix(while: { $0 !== root }) {
            if let source = (view as? LoomView).flatMap({ element(in: $0, at: point) }) {
                return source
            }
            if view is LoomAttributedText || view is NSControl, fits(view.bounds.size) {
                return CallWindowSource(view, .control)
            }
        }
        return CallWindowSource(hit, .point(hit.convert(point, from: nil)))
    }

    private static func element(in view: LoomView, at point: NSPoint) -> CallWindowSource? {
        guard let element = view.interactiveElement(at: view.convert(point, from: nil)), !element.style.id.isEmpty, fits(view.rect(of: element).size) else {
            return nil
        }
        return CallWindowSource(view, .element(element.style.id))
    }

    private static func fits(_ size: NSSize) -> Bool {
        return size.width <= maxControlSize.width && size.height <= maxControlSize.height
    }

    private var element: (view: LoomView, element: Element)? {
        guard case let .element(id) = anchor, let view = sourceView as? LoomView else {
            return nil
        }
        return view.element(id: id).map { (view, $0) }
    }

    var rect: NSRect? {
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
        guard let view = sourceView, let window = view.window, let rect else {
            return nil
        }
        guard window.isVisible, !window.isMiniaturized, window.isOnActiveSpace, !window.styleMask.contains(.fullScreen), window.occlusionState.contains(.visible) else {
            return nil
        }
        guard !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty else {
            return nil
        }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    fileprivate var window: NSWindow? {
        return sourceView?.window
    }

    func snapshot(maximumPointSize: CGFloat) -> CGImage? {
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
            if let layer = element?.element.renderObject as? CALayer { overlay.mirror(id, onto: layer) }
        case .point:
            break
        }
    }
}

public final class CallWindowTransition {
    private static let snapshotMaxSide: CGFloat = 72
    private static let document = try? LoomScreenSource.bundled(id: "call.window.transition", bundle: .module).bundledDocument()

    public static var windowCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 16
        } else {
            return 10
        }
    }

    private let overlay: LoomOverlayWindow
    private weak var content: NSView?

    private init(overlay: LoomOverlayWindow) {
        self.overlay = overlay
    }

    private static func make(window: NSWindow, source: CallWindowSource?, rect: NSRect?, opening: Bool, cornerRadius: CGFloat) -> CallWindowTransition? {
        let frame = window.frame
        guard !LoomOverlayWindow.reducesMotion(), let document, let screenFrame = LoomOverlayWindow.screenFrame(spanning: [rect ?? frame, frame], margin: 100) else {
            return nil
        }
        func local(_ rect: NSRect) -> Value {
            return .list([.double(Double(rect.minX - screenFrame.minX)), .double(Double(screenFrame.maxY - rect.maxY)), .double(Double(rect.width)), .double(Double(rect.height))])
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
            "background": .string(hex(window.backgroundColor)),
            "snapshot": .bool(snapshot != nil)
        ]
        let overlay = LoomOverlayWindow(document: document, screenFrame: screenFrame, level: window.level, initialState: state, images: images)
        overlay.window.appearance = window.appearance
        return CallWindowTransition(overlay: overlay)
    }

    private static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else {
            return "#000000ff"
        }
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return "#" + components.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    public static func present(window: NSWindow, content: NSView, source: CallWindowSource?, cornerRadius: CGFloat, attach: @escaping () -> Void, completion: (() -> Void)? = nil) -> CallWindowTransition? {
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
        guard let transition = make(window: window, source: source, rect: sourceRect, opening: true, cornerRadius: cornerRadius) else {
            content.removeFromSuperview()
            attach()
            LoomWindowPop.show(window, content: content)
            completion?()
            return nil
        }
        let overlay = transition.overlay
        transition.content = content
        source?.window?.disableScreenUpdatesUntilFlush()
        overlay.show(above: nil, takesKey: true)
        overlay.borrow(content, into: "content") {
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
        source?.follow("sourceControl", of: overlay)
        return transition
    }

    public static func dismiss(window: NSWindow, content: NSView, source: CallWindowSource?, cornerRadius: CGFloat, completion: (() -> Void)? = nil) {
        LoomOverlayWindow.beforeNextWait {
            collapse(window: window, content: content, source: source, cornerRadius: cornerRadius, completion: completion)
        }
    }

    private static func collapse(window: NSWindow, content: NSView, source: CallWindowSource?, cornerRadius: CGFloat, completion: (() -> Void)?) {
        guard window.isVisible else {
            window.orderOut(nil)
            completion?()
            return
        }
        guard let source, let rect = source.screenRect, let transition = make(window: window, source: source, rect: rect, opening: false, cornerRadius: cornerRadius) else {
            LoomWindowPop.hide(window, content: content, completion: completion)
            return
        }
        let overlay = transition.overlay
        overlay.show(above: window)
        overlay.borrow(content, into: "content") {
            overlay.release(content)
            overlay.finish()
            completion?()
        }
        source.follow("sourceControl", of: overlay)
        window.orderOut(nil)
    }

    public func cancel() {
        if let content = self.content {
            self.overlay.release(content)
        }
        self.content = nil
        self.overlay.close()
    }
}
