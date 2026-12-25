import Foundation
import LoomCore
import LoomUI
import PlatformServices

extension LoomView: @retroactive PlatformWidgetSurface {
    public func acceptsWidgetInput(_ event: PlatformInputEvent) -> Bool { window?.firstResponder === self }
    public func resignWidgetFocus() { if window?.firstResponder === self { window?.makeFirstResponder(nil) } }
    public func onWidgetWindowChange(_ leave: (() -> Void)?) { onWindowWillChange = leave.map { action in { _ in action() } } }
    public func routeWidgetPointer(_ event: PlatformInputEvent) -> Bool { event.loomEvent.map(routeCapturedPointer) == true }
    public func capturesWidgetGesture(_ event: PlatformInputEvent) -> Bool { event.loomEvent.map(capturesGesture) == true }
    public func deliverWidgetGesture(_ event: PlatformInputEvent) { event.loomEvent.map(deliverCapturedGesture) }
    public func routeWidgetKey(_ event: PlatformInputEvent, down: Bool) { event.loomEvent.map { routeGameKey($0, down: down) } }
}
