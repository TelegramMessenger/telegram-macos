import AppKit
import PlatformServices
import PlatformMac
import LoomCore
import LoomUI

public final class LoomWindowSource {
    private enum Anchor {
        case control
        case element(String)
        case point(NSPoint)
    }

    public static func defaultFits(_ size: CGSize) -> Bool {
        size.width > 0 && size.height > 0 && size.width <= 200 && size.height <= 120
    }

    private weak var sourceView: LoomHost?
    private let anchor: Anchor

    private init(_ view: LoomHost, _ anchor: Anchor) {
        self.sourceView = view
        self.anchor = anchor
    }

    public static func underCursor(fits: (CGSize) -> Bool = defaultFits) -> LoomWindowSource? {
        guard Platform.current.application.isActive else {
            return nil
        }
        guard let hit = Platform.current.application.windowHit(at: Platform.current.input.mouseLocation),
              let window = hit.window as? NSWindow, Platform.current.application.windowState(window).isOrderedIn else {
            return nil
        }
        return at(hit.point, in: window, fits: fits)
    }

    public static func at(_ point: NSPoint, in window: NSWindow, fits: (CGSize) -> Bool = defaultFits) -> LoomWindowSource? {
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
        guard let view = sourceView?.appKitView, let window = view.window, let rect else { return nil }
        let state = Platform.current.application.windowState(window)
        guard state.isVisible && !state.isMinimized, state.isOrderedIn, window.isOnActiveSpace,
              !window.styleMask.contains(.fullScreen),
              !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty else { return nil }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    fileprivate var window: NSWindow? {
        return sourceView?.appKitView?.window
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
            if let sourceView = sourceView as? LoomKeyframeTarget { overlay.mirror(id, onto: sourceView) }
        case .element:
            if let layer = element?.element.renderObject as? CALayer { overlay.mirror(id, onto: layer) }
        case .point:
            break
        }
    }
}

public final class LoomWindowTransition {
    private var cancellation: (() -> Void)?

    private init(cancel: @escaping () -> Void) {
        cancellation = cancel
    }

    @discardableResult
    static func begin(animate: (@escaping () -> Void) -> Void, cancel: @escaping () -> Void,
                      completion: @escaping () -> Void) -> LoomWindowTransition? {
        let transition = LoomWindowTransition(cancel: cancel)
        animate {
            guard transition.cancellation != nil else { return }
            transition.cancellation = nil
            completion()
        }
        return transition.cancellation == nil ? nil : transition
    }

    static func dismiss(animate: (@escaping () -> Void) -> Void, follow: () -> Void,
                        hide: () -> Void, completion: @escaping () -> Void) {
        var hidden = false
        var finished = false
        animate {
            guard !finished else { return }
            finished = true
            if hidden { completion() }
        }
        if !finished { follow() }
        hide()
        hidden = true
        if finished { completion() }
    }

    public func cancel() {
        let stop = cancellation
        cancellation = nil
        stop?()
    }
}

public enum LoomWindowTransitionHost {
    private static let snapshotMaxSide: CGFloat = 72

    private static func local(_ rect: CGRect, in screen: CGRect) -> Value {
        .list([
            .double(Double(rect.minX - screen.minX)),
            .double(Double(screen.maxY - rect.maxY)),
            .double(Double(rect.width)),
            .double(Double(rect.height))
        ])
    }

    private static func hex(_ color: PlatformColor) -> String {
        let rgb = color.sRGB
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return "#" + components.map { String(format: "%02x", $0) }.joined()
    }

    private static func make(
        window: NSWindow,
        source: LoomWindowSource?,
        rect: NSRect?,
        opening: Bool,
        document: Document?,
        state: (_ opening: Bool, _ source: CGRect?, _ frame: CGRect, _ content: CGRect, _ screenFrame: CGRect, _ hasSnapshot: Bool) -> [String: Value]
    ) -> LoomOverlayWindow? {
        let frame = window.frame
        guard !LoomOverlayWindow.reducesMotion(), let document, let screenFrame = LoomOverlayWindow.screenFrame(spanning: [rect ?? frame, frame], margin: 100) else {
            return nil
        }
        let images = LoomSnapshotImages()
        let snapshot = opening ? source?.snapshot(maximumPointSize: snapshotMaxSide) : nil
        images.set(snapshot, for: "source")
        let initialState = state(opening, rect, frame, window.contentRect(forFrameRect: frame), screenFrame, snapshot != nil)
        let overlay = LoomOverlayWindow(document: document, screenFrame: screenFrame, level: window.level, initialState: initialState, images: images)
        overlay.window.appearance = window.appearance
        return overlay
    }

    private static func defaultState(
        opening: Bool,
        source: CGRect?,
        frame: CGRect,
        content: CGRect,
        screenFrame: CGRect,
        cornerRadius: CGFloat,
        backgroundHex: String,
        hasSnapshot: Bool
    ) -> [String: Value] {
        [
            "opening": .bool(opening),
            "source": source.map { local($0, in: screenFrame) } ?? .null,
            "frame": local(frame, in: screenFrame),
            "content": local(content, in: screenFrame),
            "cornerRadius": .double(Double(cornerRadius)),
            "background": .string(backgroundHex),
            "snapshot": .bool(hasSnapshot)
        ]
    }

    @discardableResult
    public static func present(
        window: NSWindow,
        content: LoomHost & LoomKeyframeTarget,
        document: Document?,
        source: LoomWindowSource?,
        cornerRadius: CGFloat,
        backgroundHex: String? = nil,
        attach: @escaping () -> Void,
        completion: (() -> Void)? = nil
    ) -> LoomWindowTransition? {
        let background = backgroundHex ?? hex(PlatformColor(window.backgroundColor))
        return present(window: window, content: content, document: document, source: source, state: { opening, rect, frame, contentRect, screenFrame, hasSnapshot in
            defaultState(opening: opening, source: rect, frame: frame, content: contentRect, screenFrame: screenFrame, cornerRadius: cornerRadius, backgroundHex: background, hasSnapshot: hasSnapshot)
        }, attach: attach, completion: completion)
    }

    @discardableResult
    public static func present(
        window: NSWindow,
        content: LoomHost & LoomKeyframeTarget,
        document: Document?,
        source: LoomWindowSource?,
        state: (_ opening: Bool, _ source: CGRect?, _ frame: CGRect, _ content: CGRect, _ screenFrame: CGRect, _ hasSnapshot: Bool) -> [String: Value],
        attach: @escaping () -> Void,
        completion: (() -> Void)? = nil
    ) -> LoomWindowTransition? {
        let contentView = content.appKitView
        if contentView?.window === window {
            if window.isVisible {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            } else {
                LoomWindowPop.show(window, content: contentView)
            }
            completion?()
            return nil
        }
        let sourceRect = source?.screenRect
        let source = sourceRect != nil ? source : nil
        guard let contentView,
              let overlay = make(window: window, source: source, rect: sourceRect, opening: true, document: document, state: state) else {
            content.removeFromSuperview()
            attach()
            LoomWindowPop.show(window, content: contentView)
            completion?()
            return nil
        }
        source?.window?.disableScreenUpdatesUntilFlush()
        overlay.show(above: nil, takesKey: true)
        let transition = LoomWindowTransition.begin(animate: { done in
            overlay.borrow(contentView, into: "content", completion: done)
        }, cancel: {
            overlay.release(contentView)
            overlay.close()
        }) {
            window.disableScreenUpdatesUntilFlush()
            overlay.release(contentView)
            attach()
            if contentView.window === window {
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

    public static func dismiss(
        window: NSWindow,
        content: LoomHost & LoomKeyframeTarget,
        document: Document?,
        source: LoomWindowSource?,
        cornerRadius: CGFloat,
        backgroundHex: String? = nil,
        completion: (() -> Void)? = nil
    ) {
        let background = backgroundHex ?? hex(PlatformColor(window.backgroundColor))
        dismiss(window: window, content: content, document: document, source: source, state: { opening, rect, frame, contentRect, screenFrame, hasSnapshot in
            defaultState(opening: opening, source: rect, frame: frame, content: contentRect, screenFrame: screenFrame, cornerRadius: cornerRadius, backgroundHex: background, hasSnapshot: hasSnapshot)
        }, completion: completion)
    }

    public static func dismiss(
        window: NSWindow,
        content: LoomHost & LoomKeyframeTarget,
        document: Document?,
        source: LoomWindowSource?,
        state: @escaping (_ opening: Bool, _ source: CGRect?, _ frame: CGRect, _ content: CGRect, _ screenFrame: CGRect, _ hasSnapshot: Bool) -> [String: Value],
        completion: (() -> Void)? = nil
    ) {
        LoomOverlayWindow.beforeNextWait {
            collapse(window: window, content: content, document: document, source: source, state: state, completion: completion)
        }
    }

    private static func collapse(
        window: NSWindow,
        content: LoomHost & LoomKeyframeTarget,
        document: Document?,
        source: LoomWindowSource?,
        state: (_ opening: Bool, _ source: CGRect?, _ frame: CGRect, _ content: CGRect, _ screenFrame: CGRect, _ hasSnapshot: Bool) -> [String: Value],
        completion: (() -> Void)?
    ) {
        guard window.isVisible else {
            window.orderOut(nil)
            completion?()
            return
        }
        guard let contentView = content.appKitView, let source, let rect = source.screenRect, let overlay = make(window: window, source: source, rect: rect, opening: false, document: document, state: state) else {
            LoomWindowPop.hide(window, content: content.appKitView, completion: completion)
            return
        }
        overlay.show(above: window)
        LoomWindowTransition.dismiss(animate: { done in
            overlay.borrow(contentView, into: "content", completion: done)
        }, follow: {
            source.follow("sourceControl", of: overlay)
        }, hide: {
            window.orderOut(nil)
        }) {
            overlay.release(contentView)
            overlay.finish()
            completion?()
        }
    }
}
