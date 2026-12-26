#if canImport(AppKit)
import LoomAppKit
import PlatformMac
#endif
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices

#if canImport(AppKit)
public typealias TestWindow = Window
#else
public typealias TestWindow = PortableWindow
#endif

#if canImport(AppKit)
public final class PointerWindow: Window {
    public var pointer = CGPoint.zero
    override public var mouseLocationOutsideOfEventStream: CGPoint { pointer }
}
#endif

public extension TestWindow {
    static func make(_ size: CGSize, titled: Bool = false, deferred: Bool = false) -> TestWindow {
        #if canImport(AppKit)
        let window = PointerWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: titled ? .titled : .borderless, backing: .buffered, defer: deferred)
        window.isReleasedWhenClosed = false
        return window
        #else
        return PortableWindow(size: size)
        #endif
    }

    func mouseEvent(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) -> PlatformInputEvent {
        #if canImport(AppKit)
        let type = NSEvent.EventType(rawValue: UInt(kind.mask.trailingZeroBitCount))!
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 0, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        #else
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: self, clickCount: clicks, modifiers: .holding(modifiers), location: point)
        #endif
    }

    func mouse(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) {
        let event = mouseEvent(kind, at: point, clicks: clicks, modifiers: modifiers)
        #if canImport(AppKit)
        (self as? PointerWindow)?.pointer = point
        sendEvent(event.native()!)
        #else
        sendEvent(event)
        #endif
    }
}

#if !canImport(AppKit)
public extension DesktopKeyModifiers {
    static func holding(_ modifiers: PlatformModifierFlags) -> DesktopKeyModifiers {
        DesktopKeyModifiers([DesktopKeyModifiers.shift, .control, .alt, .meta].filter { modifiers.isSuperset(of: $0.platformFlags) })
    }
}
#endif
