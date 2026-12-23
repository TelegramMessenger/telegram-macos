import AppKit
import PlatformServices
import Strings

public extension LoomView {
    func onAccessibility(press: @escaping () -> Bool, showMenu: @escaping () -> Bool) {
        hostAccessibilityActions = [
            #selector(NSAccessibilityProtocol.accessibilityPerformPress): press,
            #selector(NSAccessibilityProtocol.accessibilityPerformShowMenu): showMenu
        ]
    }

    func setAccessibility(role: PlatformAccessibilityRole?, actions: [PlatformAccessibilityAction]?) {
        setAccessibilityRole(role.map(NSAccessibility.Role.init))
        setAccessibilityCustomActions(actions?.map(NSAccessibilityCustomAction.init))
    }

    static func keyModifiers(_ flags: PlatformModifierFlags) -> Value { keyModifiers(NSEvent.ModifierFlags(rawValue: flags.rawValue)) }

    static func keyName(_ event: PlatformInputEvent) -> String? { (event as? NSEvent).flatMap { keyName($0) } }

    func scroll(_ event: PlatformInputEvent, in scroll: Element) { (event as? NSEvent).map { scrollWheel(with: $0, scrolling: scroll) } }
    func autoscroll(_ scroll: Element, with event: PlatformInputEvent) { (event as? NSEvent).map { autoscroll(scroll, with: $0) } }
    func handlesReveal(_ event: PlatformInputEvent, at point: CGPoint?) -> Bool { (event as? NSEvent).map { handleRevealScrollWheel($0, at: point) } ?? false }
}

public extension LoomSections {
    func handleScrollEvent(_ event: PlatformInputEvent) -> Bool { (event as? NSEvent).map { handleScrollEvent($0) } == true }
}

public extension LoomDocumentModal {
    func isPresented(in window: PlatformWindow) -> Bool { (window as? NSWindow).map { isPresented(in: $0) } == true }
}

public extension LoomSpinnerBinding {
    static func showToast(in window: PlatformWindow, cancellable: Bool, cancel: @escaping () -> Void) -> (() -> Void)? {
        (window as? NSWindow).flatMap { presentToast?($0, cancellable, cancel) }
    }
}

public extension PlatformResponder {
    func keyDown(with event: PlatformInputEvent) { (event as? NSEvent).map { keyDown(with: $0) } }
    func rightMouseDown(with event: PlatformInputEvent) { (event as? NSEvent).map { rightMouseDown(with: $0) } }
}

public extension Window {
    func point(_ point: CGPoint, from source: PlatformWindow) -> CGPoint { source === self ? point : convertFromScreen(source.convertToScreen(CGRect(origin: point, size: .zero))).origin }

    func point(of event: PlatformInputEvent) -> CGPoint? { event.hostWindow.map { point(event.locationInWindow, from: $0) } }

    func set(_ kind: PlatformEventKind, with owner: NSObject, priority: HandlerPriority = .low, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult) {
        set(mouseHandler: handler, with: owner, for: kind, priority: priority)
    }

    func remove(_ kind: PlatformEventKind, of owner: NSObject) {
        remove(object: owner, for: kind)
    }

    func set(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags?, with owner: NSObject, priority: HandlerPriority = .low, _ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult) {
        set(handler: handler, with: owner, for: key, priority: priority, modifierFlags: modifiers)
    }
}

public extension PlatformCurve {
    init(_ name: CAMediaTimingFunctionName) {
        switch name {
        case .linear: self = .linear
        case .easeIn: self = .easeIn
        case .easeInEaseOut: self = .easeInOut
        case .spring: self = .spring
        default: self = .easeOut
        }
    }
}

public extension CAMediaTimingFunction {
    static func curve(_ curve: PlatformCurve) -> CAMediaTimingFunction {
        switch curve {
        case .linear: return CAMediaTimingFunction(name: .linear)
        case .easeIn: return CAMediaTimingFunction(name: .easeIn)
        case .easeOut: return CAMediaTimingFunction(name: .easeOut)
        case .easeInOut: return CAMediaTimingFunction(name: .easeInEaseOut)
        case .spring: return LoomView.scrollTimingFunction
        }
    }
}

public func symbolImage(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight = .medium) -> CGImage? {
    guard #available(macOS 11.0, *) else { return nil }
    return LoomImage(symbol: name, size: size, weight: weight)?.precomposed(color.cgColor)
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
