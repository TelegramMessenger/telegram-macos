import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
#if canImport(AppKit) && !LOOM_PORTABLE
import LoomAppKit
import PlatformMac
public typealias TestWindow = Window
public final class WindowBoundEvent: NSEvent { public weak var host: NSWindow?; public override var window: NSWindow? { host ?? super.window } }
public func offscreenRenderer(for window: NSWindow) -> PlatformLayerRenderer? {
    guard window.windowNumber == 0, var root = window.contentView?.layer else { return nil }
    CATransaction.flush()
    while let parent = root.superlayer { root = parent }
    let renderer = Platform.current.compositor.layerTargets?.makePlaceholder()?.makeRenderer(root: root)
    _ = renderer?.place(root, in: root.bounds)
    CATransaction.flush()
    return renderer
}
private final class MenuDisplay: NSScreen {
    override var frame: CGRect { CGRect(x: 0, y: 0, width: 1280, height: 800) }
    override var visibleFrame: CGRect { frame }
    override var backingScaleFactor: CGFloat { 2 }
}
public final class PointerWindow: Window {
    private lazy var menuDisplay = MenuDisplay()
    public var pointer = CGPoint.zero, hostsMenu = false
    public override var screen: NSScreen? { super.screen ?? (hostsMenu ? menuDisplay : nil) }
    public override var isKeyWindow: Bool { hostsMenu || super.isKeyWindow }
    override public var mouseLocationOutsideOfEventStream: CGPoint { pointer }
}
#else
public typealias TestWindow = PortableWindow
public extension DesktopKeyModifiers {
    static func holding(_ modifiers: PlatformModifierFlags) -> DesktopKeyModifiers {
        DesktopKeyModifiers([DesktopKeyModifiers.shift, .control, .alt, .meta].filter { modifiers.isSuperset(of: $0.platformFlags) })
    }
}
#endif

public extension TestWindow {
    static func make(_ size: CGSize, titled: Bool = false, deferred: Bool = false) -> TestWindow {
        #if canImport(AppKit) && !LOOM_PORTABLE
        let window = PointerWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: titled ? .titled : .borderless, backing: .buffered, defer: deferred)
        window.isReleasedWhenClosed = false; return window
        #else
        return PortableWindow(size: size)
        #endif
    }

    static func hosting(_ view: LoomPlatformView) -> TestWindow {
        let window = TestWindow.make(view.bounds.size, titled: true)
        window.show(view)
        return window
    }

    func show(_ view: LoomPlatformView) {
        #if canImport(AppKit) && !LOOM_PORTABLE
        contentView = view
        #else
        root.addSubview(view)
        #endif
    }

    func mouseEvent(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) -> PlatformInputEvent {
        #if canImport(AppKit) && !LOOM_PORTABLE
        let type = NSEvent.EventType(rawValue: UInt(kind.mask.trailingZeroBitCount))!
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 0, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        #else
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: self, clickCount: clicks, modifiers: .holding(modifiers), location: point)
        #endif
    }

    func mouse(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) {
        #if canImport(AppKit) && !LOOM_PORTABLE
        (self as? PointerWindow)?.pointer = point
        #endif
        sendEvent(mouseEvent(kind, at: point, clicks: clicks, modifiers: modifiers))
    }

    func press(_ kind: PlatformEventKind, at point: CGPoint, of view: LoomPlatformView, modifiers: PlatformModifierFlags = []) {
        let event = mouseEvent(kind, at: view.convert(point, to: nil), modifiers: modifiers)
        #if canImport(AppKit) && !LOOM_PORTABLE
        view.deliver(event)
        #else
        guard let view = view as? LoomView, let event = event.loomEvent, view.onHostPrimaryPointer?(event, point) != true, kind == .mouseUp else { return }
        view.click(at: point)
        #endif
    }

    func wrongPressesOnSearchCross(in view: any LoomPageView) -> [String] {
        func press(_ name: String, clears: Bool, loading: Bool = false, _ places: (CGRect, CGFloat) -> (from: CGFloat, to: CGFloat)) -> String? {
            for (state, value) in ["loading": .bool(loading), "query": "note", "open": true] as [String: Value] { view.publish(state, value) }
            view.updateNow()
            guard let mark = view.pageRect(id: "search-clear").map({ $0.insetBy(dx: loading ? 0 : 4, dy: loading ? 0 : 4) }), let glass = view.pageRect(id: "search-icon") else { return name + ": not shown" }
            let (from, to) = places(mark, glass.midX)
            #if canImport(AppKit) && !LOOM_PORTABLE
            for (kind, x, send) in [(PlatformEventKind.mouseDown, from, view.mouseDown), (.mouseDragged, to, view.mouseDragged), (.mouseUp, to, view.mouseUp)] as [(PlatformEventKind, CGFloat, (NSEvent) -> Void)] { send(mouseEvent(kind, at: view.convert(CGPoint(x: x, y: mark.midY), to: nil)).native()!) }
            #else
            guard from == to else { return nil }
            (view as? LoomView)?.click(at: CGPoint(x: to, y: mark.midY))
            #endif
            view.updateNow()
            return (view.runtime.value(of: "query") != "") != clears ? nil : name
        }
        return [
            press("across the cross and its 4 points", clears: true) { mark, _ in (mark.minX - 3, mark.maxX + 3) },
            press("4 points before the cross", clears: true) { mark, _ in (mark.minX - 3, mark.minX - 3) },
            press("4 points after the cross", clears: true) { mark, _ in (mark.maxX + 3, mark.maxX + 3) },
            press("past the 4 points", clears: false) { mark, _ in (mark.maxX + 5, mark.maxX + 5) },
            press("released off the cross", clears: false) { mark, away in (mark.midX, away) },
            press("pressed off the cross", clears: false) { mark, away in (away, mark.midX) },
            press("on the spinner", clears: true, loading: true) { mark, _ in (mark.midX, mark.midX) },
            press("beside the spinner", clears: false, loading: true) { mark, _ in (mark.maxX + 1, mark.maxX + 1) },
            press("released beside the spinner", clears: false, loading: true) { mark, _ in (mark.midX, mark.maxX + 1) },
        ].compactMap { $0 }
    }
}
