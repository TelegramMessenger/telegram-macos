import Foundation
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import Strings

public protocol HandlerWindow: PlatformWindow {
    var focusTarget: LoomFocusTarget? { get }
    var isComposingText: Bool { get }
    @discardableResult func makeFirstResponder(_ target: LoomFocusTarget?) -> Bool
    func removeAllHandlers(for object: AnyObject)
    func point(_ point: CGPoint, from source: PlatformWindow) -> CGPoint
    func point(of event: PlatformInputEvent) -> CGPoint?
    func remove(_ kind: PlatformEventKind, of owner: AnyObject)
    func set(_ kind: PlatformEventKind, with owner: AnyObject, priority: HandlerPriority, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult)
    func set(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags?, with owner: AnyObject, priority: HandlerPriority, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult)
    func set(responder: @escaping () -> LoomFocusTarget?, with object: AnyObject?, priority: HandlerPriority, ignoreKeys: [KeyboardKey])
    func set(shortcut command: String, with object: AnyObject, priority: HandlerPriority, handler: @escaping (PlatformInputEvent?) -> KeyHandlerResult)
}

extension Window: HandlerWindow {}

public extension HandlerWindow {
    func fly(_ layer: LoomHostLayer, from: CGPoint, to: CGPoint, completion: ((Bool) -> Void)? = nil) -> PlatformHost? {
        guard let window = self as? Window, let layer = layer.appKitLayer else { return nil }
        return LoomParabola.animate(layer, fromPoint: from, toPoint: to, in: window, completion: completion)
    }
}

public typealias GlassTransform = LoomAppKit.CATransform3D

public protocol OverlayWindow: HandlerWindow {
    var isAttached: Bool { get }
    func attach()
    func detach()
    func followHost()
    func show(_ view: LoomView)
}

extension CompanionWindow: OverlayWindow {
    public func show(_ view: LoomView) { contentView = view }
}

public protocol PointerHandler: AnyObject {
    func didRender(_ view: LoomView)
    func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool
    func windowChanged(_ view: LoomView)
    func detach(_ view: LoomView)
}

public extension PointerHandler {
    func didRender(_ view: LoomView) {}
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
}

private final class HandlerPlugin: PointerPlugin {
    let handler: PointerHandler
    init(_ handler: PointerHandler) { self.handler = handler }
    override func didRender(_ view: LoomView) { handler.didRender(view) }
    override func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool { handler.pressed(view, at: point, event: event) }
    override func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseDragged(view, at: point) }
    override func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseUp(view, at: point) }
    override func windowChanged(_ view: LoomView) { handler.windowChanged(view) }
    override func detach(_ view: LoomView) { handler.detach(view) }
}

public func pointerPlugin(_ handler: PointerHandler) -> LoomViewPlugin { HandlerPlugin(handler) }
public func nativeSlot(_ id: String) -> LoomViewSlot? { LoomNativeSlots.slot(id, ()) }
public func nativeSlot<Input>(_ id: String, _ input: Input) -> LoomViewSlot? { LoomNativeSlots.slot(id, input) }
public func popupPanel(_ rect: CGRect, holding owner: AnyObject? = nil) -> PlatformWindow { MenuPanelWindow(popup: rect, holding: owner) }
public func overlayWindow(over host: HandlerWindow, margin: CGFloat) -> OverlayWindow? { (host as? Window).map { CompanionWindow(over: $0, margin: margin) } }
public func focusAnchor(copied: @escaping () -> Void, resigned: @escaping () -> Void) -> LoomFocusTarget { FocusAnchor(copied: copied, resigned: resigned) }
public func controlClickHandled() { Window.lastHandledControlClickTimestamp = PlatformClock.now }

public func symbolImage(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight = .medium) -> CGImage? {
    guard #available(macOS 11.0, *) else { return nil }
    return LoomImage(symbol: name, size: size, weight: weight)?.precomposed(color.cgColor)
}

public extension LoomView {
    var handlerWindow: HandlerWindow? { window as? Window }
    func claimsWindowDrag(at point: CGPoint, within rect: CGRect) -> Bool { (window as? Window)?.claimWindowDragHit(for: self, atLocal: point, within: rect) ?? false }
    func dropStaleMoves() { layer?.dropStaleMoves() }
    func pointerHandler<Handler: PointerHandler>(_: Handler.Type) -> Handler? { plugin(HandlerPlugin.self)?.handler as? Handler }
    func tooltip(_ rects: [CGRect], text: @escaping () -> String) -> AnyObject { HoverTooltip(rects, in: self, text: text) }
    func trackHover(moved: ((CGPoint?) -> Void)? = nil, exited: @escaping () -> Void = {}) -> AnyObject { HoverTracker(self, moved: moved, exited: exited) }
    func dragFile(_ path: String, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: CGImage, ended: @escaping () -> Void) -> AnyObject {
        let session = DragSession(owner: owner, leavesApp: true) { _, _ in ended() }
        session.begin(.file(path), from: self, event: event, frame: frame, image: image, size: frame.size)
        return session
    }
}

public extension LoomHost {
    func protectFromCapture(_ enabled: Bool) {
        guard let view = appKitView, let layer = view.layer else { return }
        Platform.current.captureProtection.setProtected(enabled, for: .layer(layer, width: Double(view.bounds.width), height: Double(view.bounds.height)))
    }
}

public extension Array where Element == LoomHostLayer {
    func conceal(key: String, safety: TimeInterval) { LoomLayerConceal.hide(compactMap(\.appKitLayer), key: key, safety: safety) }
    func reveal(key: String) { LoomLayerConceal.show(compactMap(\.appKitLayer), key: key) }
    func displayed(_ frame: CGRect, in root: LoomView) -> (windowFrame: CGRect, image: CGImage)? {
        let layers = compactMap(\.appKitLayer)
        guard let window = root.window, let rootLayer = root.layer,
              let reference = layers.first(where: { LoomLayerSnapshot.opacity(of: $0, relativeTo: rootLayer) > 0 }) else { return nil }
        let model = reference.convert(reference.bounds, to: rootLayer), shown = LoomLayerSnapshot.frame(of: reference, relativeTo: rootLayer)
        let rect = frame.offsetBy(dx: shown.minX - model.minX, dy: shown.minY - model.minY).intersection(root.bounds.intersection(root.visibleRect))
        return LoomLayerSnapshot.image(of: layers, in: rect, relativeTo: rootLayer, scale: window.backingScaleFactor).map { (root.convert(rect, to: nil), $0) }
    }
    var firstContents: Any? {
        lazy.compactMap { host in host.appKitLayer.flatMap { $0.contents ?? (($0.sublayers ?? []) as [LoomHostLayer]).firstContents } }.first
    }
}
