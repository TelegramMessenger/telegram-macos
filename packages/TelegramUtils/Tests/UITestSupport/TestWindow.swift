import Foundation
import LoomSignalBridge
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
}
