import Foundation
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramTheme

public protocol HandlerWindow: PlatformWindow {
    var focusTarget: LoomFocusTarget? { get }
    var isComposingText: Bool { get }
    var hasTextResponder: Bool { get }
    var hasEditableTextResponder: Bool { get }
    var copyhandler: (() -> Void)? { get set }
    var pastehandler: (() -> Bool)? { get set }
    var closeInterceptor: (() -> Bool)? { get set }
    var exposure: Signal<Bool, NoError> { get }
    func matchLevel(of window: PlatformWindow)
    func refocus()
    func makeKeyAndOrderFront(_ sender: Any?)
    func orderFront(_ sender: Any?)
    func orderOut(_ sender: Any?)
    @discardableResult func makeFirstResponder(_ target: LoomFocusTarget?) -> Bool
    func setTyping(_ typing: Bool, over main: PlatformWindow)
    func raise(by offset: CGFloat, display: Bool)
    func removeAllHandlers(for object: AnyObject)
    func sendEvent(_ event: PlatformInputEvent)
    func point(_ point: CGPoint, from source: PlatformWindow) -> CGPoint
    func point(of event: PlatformInputEvent) -> CGPoint?
    func remove(_ kind: PlatformEventKind, of owner: AnyObject)
    func remove(_ key: KeyboardKey, of owner: AnyObject)
    func set(_ kind: PlatformEventKind, with owner: AnyObject, priority: HandlerPriority, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult)
    func set(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags?, with owner: AnyObject, priority: HandlerPriority, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult)
    func set(responder: @escaping () -> LoomFocusTarget?, with object: AnyObject?, priority: HandlerPriority, ignoreKeys: [KeyboardKey])
    func set(shortcut command: String, with object: AnyObject, priority: HandlerPriority, handler: @escaping (PlatformInputEvent?) -> KeyHandlerResult)
}

extension Window: DocumentWindow, DialogWindow, CallWindow {}

public extension HandlerWindow {
    func fly(_ layer: LoomHostLayer, from: CGPoint, to: CGPoint, completion: ((Bool) -> Void)? = nil) -> PlatformHost? {
        guard let window = self as? Window, let layer = layer.appKitLayer else { return nil }
        return LoomParabola.animate(layer, fromPoint: from, toPoint: to, in: window, completion: completion)
    }
}

public protocol FirstMouseWindow: AnyObject {
    var acceptFirstMouse: Bool { get }
}

public protocol MainCapableWindow: AnyObject {
    var isMiniaturized: Bool { get }
    func makeMain()
    func makeKey()
}

extension Window: FirstMouseWindow, MainCapableWindow {}

public protocol FloatingOverlayWindow: HandlerWindow, DesktopWindow, FirstMouseWindow, MainCapableWindow {
    var closeRequest: (() -> Void)? { get set }
    var passesAccessibility: ((CGPoint) -> Bool)? { get set }
    var scrollRoute: ((PlatformInputEvent) -> Bool)? { get set }
    var displayFrame: CGRect? { get }
    var displayRate: Int? { get }
    var _canBecomeKey: Bool { get set }
    var _canBecomeMain: Bool { get set }
    func follow(_ appearance: PlatformAppearance)
    func place(_ frame: CGRect, contentOrigin: CGPoint, display: Bool)
    func resignKey()
    func close()
    func keyDownInFirstResponder(_ event: PlatformInputEvent) -> Bool
}

extension PassThroughWindow: FloatingOverlayWindow {}

public func makeFloatingOverlay(frame: CGRect, title: String) -> FloatingOverlayWindow {
    PassThroughWindow(frame: frame, title: title)
}

public typealias GlassTransform = LoomAppKit.CATransform3D
public typealias WindowSource = LoomAppKit.LoomWindowSource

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

public protocol PopupWindow: HandlerWindow {
    var isVisible: Bool { get }
    var keyWindowUpdater: Signal<Bool, NoError> { get }
    func fill(with panel: LoomMenuPanel, named name: String)
    func show(below window: LoomHostWindow)
    func takeMain()
    func leave(restoring preferred: HandlerWindow?)
}

extension MenuPanelWindow: PopupWindow {
    public func fill(with panel: LoomMenuPanel, named name: String) { (self.name, contentView) = (name, panel.view) }
    public func show(below window: LoomHostWindow) {
        makeKeyAndOrderFront(nil)
        order(.below, relativeTo: window.windowNumber)
    }
    public func takeMain() {
        _canBecomeMain = true
        makeMain()
    }
    public func leave(restoring preferred: HandlerWindow?) {
        let wasMain = isMainWindow
        orderOut(nil)
        if wasMain, let preferred { restoreMainWindow(after: self, preferred: preferred as? Window) }
    }
}

public func popupWindow(_ rect: CGRect) -> PopupWindow { MenuPanelWindow(popup: rect) }

public protocol DocumentWindow: HandlerWindow {
    var undoHistory: UndoManager? { get set }
    func markDocumentEdited(_ edited: Bool)
    func presentDocument(_ content: LoomScreenHost, installHandlers: () -> Void)
    func detachDocument(_ content: LoomScreenHost)
    func close()
}

public func documentWindow(name: String, title: String, size: CGSize, minimum: CGSize) -> DocumentWindow {
    Window.makeDocumentWindow(name: name, title: title, size: size, minimum: minimum)
}

public protocol DialogWindow: HandlerWindow {
    func presentDialog(size: CGSize)
    func hideDialog()
}

public func dialogWindow(_ content: LoomView, title: String, background: PlatformColor, isDark: Bool) -> DialogWindow {
    Window.makeDialogWindow(content, title: title, background: background, isDark: isDark)
}

public func pickerWindow(_ content: LoomScreenHost, name: String, size: CGSize) -> HandlerWindow { Window.makePickerWindow(content, name: name, size: size) }

public protocol CallWindow: HandlerWindow, DesktopWindow {
    var fullScreen: Signal<Bool, NoError> { get }
    var unoccluded: Signal<Bool, NoError> { get }
    var isPinned: Bool { get set }
    func performZoom(_ sender: Any?)
    func styleForCall()
    func hostCall(_ page: LoomScreenHost) -> LoomNavigationHost
    func detachCall()
    func contentPoint(of event: PlatformInputEvent) -> CGPoint?
    func afterFullScreen(_ action: @escaping () -> Void)
    func presentCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: WindowSource?, completion: @escaping () -> Void) -> Flight?
    func dismissCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: WindowSource?, completion: @escaping () -> Void)
}

public func callWindow(_ rect: CGRect, minimum: CGSize, name: String, appearance: PlatformAppearance) -> CallWindow {
    Window.makeCallWindow(rect: rect, minSize: minimum, name: name, appearance: appearance)
}

public func observeFrame(of host: LoomHost, _ changed: @escaping () -> Void) -> () -> Void { host.observeFrame(changed) }

public func pageStrip() -> PageStrip { HostedPageStrip() }
public typealias StageWindow = HandlerWindow & DesktopWindow
public func galleryWindow(_ frame: CGRect, title: String, on screen: PlatformScreen?) -> StageWindow { Window.makeGalleryWindow(frame, title: title, on: screen) }
public func playbackWindow(_ frame: CGRect, on screen: PlatformScreen, routingKeysTo parent: HandlerWindow?) -> StageWindow { Window.makePlaybackWindow(frame, on: screen, routingKeysTo: parent as? Window) }

public func confirmCritical(_ title: String, _ text: String, keep: String, destroy: String) -> Bool {
    Window.confirmCritical(title, text, keep: keep, destroy: destroy)
}

public extension LoomScreenController {
    func presentNotice(size: CGSize, for window: PlatformWindow) -> (() -> Void)? {
        loadViewIfNeeded(CGRect(origin: .zero, size: size))
        view.autoresizingMask = []
        guard let window = window as? Window, let notice = LoomModalView.present(view, size: size, for: window, style: .init(dim: nil, shadow: false), appear: .scaleCenter, key: screenId, options: [.contentBelowBackground, .redirectMouseAfterClosing]) else { return nil }
        return { [weak notice] in notice?.close() }
    }
}

public extension LoomScreens {
    @discardableResult
    static func open(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], window: PlatformWindow, source: LoomModalSource = .automatic, onClose: (() -> Void)? = nil, onResult: ((Value) -> Void)? = nil) -> LoomPresentable? {
        open(id, context: context, state: state, native: native, window: window as? Window, source: source, onClose: onClose, onResult: onResult)
    }

    @discardableResult
    static func notice(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, event: String, arguments: [Value] = [], state: [String: Value] = [:], libraries: LoomLibraries? = nil, for window: PlatformWindow, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> Bool {
        (window as? Window).map { notice(source, environment: environment, account: account, event: event, arguments: arguments, state: state, libraries: libraries, for: $0, onResult: onResult, onClose: onClose) } ?? false
    }
}

public protocol FloatingPicture: AnyObject {
    var pose: (frame: CGRect, alpha: CGFloat, transform: GlassTransform)? { get }
    func play(_ motion: Value, key: String, in frame: CGRect, to end: (frame: CGRect, alpha: CGFloat, transform: GlassTransform), completion: @escaping () -> Void) -> Bool
}

extension FloatingPreview: FloatingPicture {}

public func floatingPicture(_ image: LoomPixelImage, frame: CGRect) -> FloatingPicture { FloatingPreview(image, frame: frame) }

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
public func windowControlsInset() -> CGFloat { Window.controlsInset }
public func controlClickHandled() { Window.lastHandledControlClickTimestamp = PlatformClock.now }

public func symbolImage(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight = .medium) -> LoomPixelImage? {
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
    func dragFile(_ path: String, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, ended: @escaping () -> Void) -> AnyObject {
        let session = DragSession(owner: owner, leavesApp: true) { _, _ in ended() }
        session.begin(.file(path), from: self, event: event, frame: frame, image: image, size: frame.size)
        return session
    }
    func dragToken(_ token: String, _ type: PlatformPasteboardType, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, size: CGSize,
                   moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) -> AnyObject {
        let session = DragSession(owner: owner, leavesApp: false, moved: moved, ended: ended)
        session.begin(.token(token, type), from: self, event: event, frame: frame, image: image, size: size)
        return session
    }
    func acceptDrops(_ handler: PlatformDropHandler) -> AnyObject {
        let target = HostDropTarget(handler)
        hostDrop = target
        return target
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
    func displayed(_ frame: CGRect, in root: LoomView) -> (windowFrame: CGRect, image: LoomPixelImage)? {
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
