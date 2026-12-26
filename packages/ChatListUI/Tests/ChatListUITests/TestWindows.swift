#if canImport(AppKit)
import LoomAppKit
#endif
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices

#if canImport(AppKit)
typealias TestWindow = Window

private final class PointerWindow: Window {
    var pointer = CGPoint.zero
    override var mouseLocationOutsideOfEventStream: CGPoint { pointer }
}
#else
typealias TestWindow = PortableWindow
#endif

extension UITestBootstrap {
    static func pointerWindow(size: CGSize) -> TestWindow {
        #if canImport(AppKit)
        let window = PointerWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
        #else
        return PortableWindow(size: size)
        #endif
    }

    #if !canImport(AppKit)
    static func desktopModifiers(_ modifiers: PlatformModifierFlags) -> DesktopKeyModifiers {
        DesktopKeyModifiers([DesktopKeyModifiers.shift, .control, .alt, .meta].filter { modifiers.isSuperset(of: $0.platformFlags) })
    }
    #endif
}

extension TestWindow {
    static func hosting(_ view: LoomPlatformView) -> TestWindow {
        let window = UITestBootstrap.pointerWindow(size: view.bounds.size)
        window.show(view)
        return window
    }

    func show(_ view: LoomPlatformView) {
        #if canImport(AppKit)
        contentView = view
        #else
        root.addSubview(view)
        #endif
    }

    func mount(_ host: LoomHost) {
        #if canImport(AppKit)
        host.appKitView.map { contentView?.addSubview($0) }
        #else
        (host as? LoomHostView).map(root.addSubview)
        #endif
    }

    func mouseEvent(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) -> PlatformInputEvent {
        #if canImport(AppKit)
        let type = NSEvent.EventType(rawValue: UInt(kind.mask.trailingZeroBitCount))!
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 0, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        #else
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: self, clickCount: clicks, modifiers: UITestBootstrap.desktopModifiers(modifiers), location: point)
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
