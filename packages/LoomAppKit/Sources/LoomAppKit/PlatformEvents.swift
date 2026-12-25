import AppKit
import PlatformServices
import Strings

public extension LoomView {
    static var focusedEventRoute: (LoomView) -> (NSEvent) -> Bool = { $0.routeCapturedPointer }
}

public extension PlatformResponder {
    func keyDown(with event: PlatformInputEvent) { (event as? NSEvent).map { keyDown(with: $0) } }
    func rightMouseDown(with event: PlatformInputEvent) { (event as? NSEvent).map { rightMouseDown(with: $0) } }
}

public extension Window {
    func point(_ point: CGPoint, from source: PlatformWindow) -> CGPoint { source === self ? point : convertFromScreen(source.convertToScreen(CGRect(origin: point, size: .zero))).origin }

    func point(of event: PlatformInputEvent) -> CGPoint? { event.hostWindow.map { point(event.locationInWindow, from: $0) } }
}

public final class HoverTooltip: NSObject {
    public private(set) weak var host: LoomView?
    public let text: () -> String
    private var tags: [Int] = []

    public init(_ tips: [CGRect], in host: LoomView, text: @escaping () -> String) {
        (self.host, self.text) = (host, text)
        super.init()
        tags = tips.map { host.addToolTip($0, owner: self, userData: nil) }
    }

    deinit { if let host { tags.forEach(host.removeToolTip) } }

    @objc(view:stringForToolTip:point:userData:) private func text(_ view: AnyObject, tag: Int, point: CGPoint, data: OpaquePointer?) -> String {
        view === host && tags.contains(tag) ? text() : ""
    }
}

public final class HoverTracker: NSObject {
    private weak var view: LoomView?
    private let moved: ((CGPoint?) -> Void)?
    private let exited: () -> Void
    private var area: NSTrackingArea?

    public init(_ view: LoomView, moved: ((CGPoint?) -> Void)? = nil, exited: @escaping () -> Void = {}) {
        (self.view, self.moved, self.exited) = (view, moved, exited)
        super.init()
        let area = NSTrackingArea(rect: .zero, options: moved == nil ? [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow]
            : [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate], owner: self)
        view.addTrackingArea(area)
        self.area = area
    }

    deinit { if let area { view?.removeTrackingArea(area) } }

    @objc(mouseEntered:) private func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    @objc(cursorUpdate:) private func cursorUpdate(with event: NSEvent) { mouseMoved(with: event) }
    @objc(mouseMoved:) private func mouseMoved(with event: NSEvent) { if let view { moved?(view.convert(event.locationInWindow, from: nil)) } }

    @objc(mouseExited:) private func mouseExited(with _: NSEvent) {
        moved?(nil)
        exited()
    }
}
