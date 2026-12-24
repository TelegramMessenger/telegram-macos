#if !os(macOS)
import Foundation
import LoomCore
import LoomUI
import PlatformServices

final class PortablePointerPlugin: LoomViewPlugin {
    let handler: PointerHandler
    init(_ handler: PointerHandler) { self.handler = handler }
    func didRender(_ view: LoomView) { handler.didRender(view) }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { event.platformEvent.map { handler.pressed(view, at: point, event: $0) } == true }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseDragged(view, at: point) }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseUp(view, at: point) }
    func windowChanged(_ view: LoomView) { handler.windowChanged(view) }
    func detach(_ view: LoomView) { handler.detach(view) }
}

extension LoomView: @retroactive PlatformWidgetSurface {
    public func acceptsWidgetInput(_ event: PlatformInputEvent) -> Bool { window?.firstResponder === self }
    public func resignWidgetFocus() { if window?.firstResponder === self { window?.makeFirstResponder(nil) } }
    public func onWidgetWindowChange(_ leave: (() -> Void)?) { onWindowWillChange = leave.map { action in { _ in action() } } }
    public func routeWidgetPointer(_ event: PlatformInputEvent) -> Bool { event.loomEvent.map(routeCapturedPointer) == true }
    public func capturesWidgetGesture(_ event: PlatformInputEvent) -> Bool { false }
    public func deliverWidgetGesture(_ event: PlatformInputEvent) {}
    public func routeWidgetKey(_ event: PlatformInputEvent, down: Bool) {}
}
#endif
