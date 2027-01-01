import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Strings
import SwiftSignalKit

public protocol HandlerWindow: PlatformWindow, LoomRoutedWindow {
    var isComposingText: Bool { get }
    var hasTextResponder: Bool { get }
    var hasEditableTextResponder: Bool { get }
    var isEditingText: Bool { get }
    var hasSearchFieldResponder: Bool { get }
    var inLiveResize: Bool { get }
    var copyhandler: (() -> Void)? { get set }
    var pastehandler: (() -> Bool)? { get set }
    var closeInterceptor: (() -> Bool)? { get set }
    var exposure: Signal<Bool, NoError> { get }
    var keyWindowUpdater: Signal<Bool, NoError> { get }
    func matchLevel(of window: PlatformWindow)
    var modalInset: CGFloat { get }
    var mainNavigation: LoomNavigationHost? { get }
    func onCloseModals(_ close: @escaping (HandlerWindow) -> Void)
    func dimControls(alpha: CGFloat, for owner: ObjectIdentifier)
    func hideSheets()
    func place(_ frame: CGRect, below window: LoomHostWindow?)
    func claimsDrag(_ view: any LoomPageView, at point: CGPoint, within rect: CGRect) -> Bool
    func orderFront(_ sender: Any?)
    func deminiaturize(_ sender: Any?)
    func performClose(_ sender: Any?)
    func orderOut(_ sender: Any?)
    @discardableResult func makeFirstResponder(_ target: LoomFocusTarget?) -> Bool
    func setTyping(_ typing: Bool, over main: PlatformWindow)
    func sendEvent(_ event: PlatformInputEvent)
}

public protocol OverlayWindow: HandlerWindow {
    var isAttached: Bool { get }
    func attach()
    func detach()
    var host: HandlerWindow? { get }
    var margin: CGFloat { get }
    func setFrame(_ frame: CGRect, display: Bool, animate: Bool)
    func show(_ view: any LoomPageView)
}

public protocol PopupWindow: HandlerWindow {
    var isVisible: Bool { get }
    func fill(with panel: LoomMenuPanel, named name: String)
    func show(below window: LoomHostWindow)
    func takeMain()
    func leave(restoring preferred: HandlerWindow?)
}

public protocol DocumentWindow: HandlerWindow {
    var undoHistory: UndoManager? { get set }
    func markDocumentEdited(_ edited: Bool)
    func presentDocument(_ content: LoomScreenHost, installHandlers: () -> Void)
    func detachDocument(_ content: LoomScreenHost)
    func close()
}

public protocol DialogWindow: HandlerWindow {
    func presentDialog(size: CGSize)
}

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
    func presentCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: (any WindowSource)?, completion: @escaping () -> Void) -> Flight?
    func dismissCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: (any WindowSource)?, completion: @escaping () -> Void)
}

public protocol FirstMouseWindow: AnyObject {
    var acceptFirstMouse: Bool { get }
}

public protocol MainCapableWindow: AnyObject {
    var isMiniaturized: Bool { get }
    func makeMain()
    func makeKey()
}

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

public protocol FloatingPicture: AnyObject {
    var pose: (frame: CGRect, alpha: CGFloat, transform: GlassTransform)? { get }
    func play(_ motion: Value, key: String, in frame: CGRect, to end: (frame: CGRect, alpha: CGFloat, transform: GlassTransform), completion: @escaping () -> Void) -> Bool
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

public protocol LoomWindowFlight: AnyObject {
    static var document: Document? { get }
    static func fits(_ size: CGSize) -> Bool
    static func local(_ rect: CGRect, in screen: CGRect) -> [Double]
    static func hex(_ color: PlatformColor) -> String
    static func begin(animate: (@escaping () -> Void) -> Void, cancel: @escaping () -> Void, completion: @escaping () -> Void) -> Self?
    static func dismiss(animate: (@escaping () -> Void) -> Void, follow: () -> Void, hide: () -> Void, completion: @escaping () -> Void)
}

public protocol WindowSource: AnyObject {}

#if os(macOS) && !LOOM_PORTABLE
public typealias GlassTransform = LoomPluginTransform
public extension LoomPlatformView {
    var slotName: String? {
        get { identifier?.rawValue }
        set { identifier = newValue.map { .init($0) } }
    }
}
#else
public typealias GlassTransform = LoomTransform3D
#endif
public typealias StageWindow = HandlerWindow & DesktopWindow

public protocol ModalOverlay: AnyObject {
    var overlay: HandlerWindow { get }
    var main: HandlerWindow? { get }
    func covers(_ window: HandlerWindow) -> Bool
    func onClose(_ close: @escaping (HandlerWindow) -> Void)
}

public enum PopoverMotion { case classic, reveal, bottomRight }

public protocol PopoverPanel: AnyObject {
    func move(to frame: CGRect, corner: CGFloat)
    func tint(_ background: LoomColor)
    func appear(_ motion: PopoverMotion, from source: CGRect, of owner: LoomHost, completion: @escaping (Bool) -> Void)
    func fade(completion: @escaping () -> Void)
    func remove()
}

public func windowsExposed(_ windows: @escaping () -> [AnyObject] = { Platform.current.application.openWindows }) -> Signal<Bool, NoError> {
    Signal { subscriber in
        let report = {
            let open = windows().compactMap { $0 as? HandlerWindow }
            subscriber.putNext(open.isEmpty || open.contains(where: \.isExposed))
        }
        let observation = NotificationCenter.default.observe([Platform.current.application.notification(.windowDidChangeOcclusion)], report)
        report()
        return ActionDisposable { observation.cancel() }
    } |> distinctUntilChanged
}

public extension HandlerWindow {
    func native<Native>() -> Native { self as! Native }
    func point(_ point: CGPoint, from source: PlatformWindow) -> CGPoint { source === self ? point : convertFromScreen(source.convertToScreen(CGRect(origin: point, size: .zero))).origin }
    func point(of event: PlatformInputEvent) -> CGPoint? { event.hostWindow.map { point(event.locationInWindow, from: $0) } }

    func fly(_ layer: LoomHostLayer, from: CGPoint, to: CGPoint, completion: ((Bool) -> Void)? = nil) -> PlatformHost? {
        guard let layer = layer.drawn, let window = self as? LoomPlatformWindow else {
            completion?(true)
            return nil
        }
        let overlay: LoomHost = LoomParabola.animate(layer, fromPoint: from, toPoint: to, in: window, completion: completion)
        return overlay as? PlatformHost
    }
}

public extension OverlayWindow {
    func followHost() {
        guard let frame = host?.frame.insetBy(dx: -margin, dy: -margin), frame != self.frame else { return }
        setFrame(frame, display: false, animate: false)
    }
}

public extension LoomPageView {
    var handlerWindow: HandlerWindow? { window as? HandlerWindow }
    var menuInput: PlatformInputEvent? { (menuEvent as LoomInputEvent?)?.platformEvent }
}
