import AppKit
import LoomCore
import LoomUI
import PlatformMac

public final class LoomWindowStage {
    private let window: NSWindow
    private let content: LoomHost & LoomKeyframeTarget

    public init(window: NSWindow, content: LoomHost & LoomKeyframeTarget) {
        (self.window, self.content) = (window, content)
    }

    public var frame: CGRect { window.frame }
    public var contentFrame: CGRect { window.contentRect(forFrameRect: window.frame) }
    public var background: PlatformColor { PlatformColor(window.backgroundColor) }
    public var isShown: Bool { window.isVisible }
    public var holdsContent: Bool { content.appKitView?.window === window }
    public var reducesMotion: Bool { LoomOverlayWindow.reducesMotion() }

    public func flightFrame(spanning rects: [CGRect], margin: CGFloat) -> CGRect? {
        LoomOverlayWindow.screenFrame(spanning: rects, margin: margin)
    }

    public func raise() {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    public func popIn() { LoomWindowPop.show(window, content: content.appKitView) }
    public func popOut(_ completion: (() -> Void)?) { LoomWindowPop.hide(window, content: content.appKitView, completion: completion) }
    public func detachContent() { content.removeFromSuperview() }
    public func orderOut() { window.orderOut(nil) }
    public func holdUpdates() { window.disableScreenUpdatesUntilFlush() }
    public func holdUpdates(of other: PlatformWindow?) { (other as? NSWindow)?.disableScreenUpdatesUntilFlush() }

    public func land() {
        window.alphaValue = 1
        raise()
        LoomWindowPop.fadeInTitlebar(of: window)
    }

    public func makeFlight(_ document: Document, frame: CGRect, state: [String: Value], images: LoomImageSource) -> LoomWindowFlight {
        let overlay = LoomOverlayWindow(document: document, screenFrame: frame, level: window.level, initialState: state, images: images)
        overlay.window.appearance = window.appearance
        return LoomWindowFlight(overlay, window: window, content: content)
    }
}

public final class LoomWindowFlight {
    private let overlay: LoomOverlayWindow
    private weak var window: NSWindow?
    private weak var content: (LoomHost & LoomKeyframeTarget)?

    init(_ overlay: LoomOverlayWindow, window: NSWindow, content: LoomHost & LoomKeyframeTarget) {
        (self.overlay, self.window, self.content) = (overlay, window, content)
    }

    public func show(aboveWindow: Bool) { overlay.show(above: aboveWindow ? window : nil, takesKey: !aboveWindow) }

    public func carry(into id: String, landed: @escaping () -> Void) {
        if let content { overlay.borrow(content, into: id, completion: landed) }
    }

    public func releaseContent() {
        if let view = content?.appKitView { overlay.release(view) }
        content = nil
    }

    public func mirror(_ id: String, onto target: LoomKeyframeTarget) { overlay.mirror(id, onto: target) }
    public func finish() { overlay.finish() }
    public func close() { overlay.close() }
}
