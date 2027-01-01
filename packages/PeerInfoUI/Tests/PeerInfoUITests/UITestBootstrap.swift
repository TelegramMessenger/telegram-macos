#if canImport(AppKit)
@_exported import AppKit
@_exported import LoomAppKit
#else
@_exported import LoomSignalBridge
typealias Window = PortableWindow
#endif
import ThemeTestSupport
import UITestSupport
import InAppSettings
import Colors
import LoomCore
import LoomUI
import PlatformServices

#if canImport(AppKit)
typealias LoomHostedView = NSView
extension NSView {
    var clipsContent: Bool { get { layer?.masksToBounds == true || layer?.mask.map { (($0 as? CAShapeLayer)?.path?.boundingBoxOfPath.minY ?? 0) >= 0 } == true } set { layer?.masksToBounds = newValue } }
}
let wheelNotch = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:))!
#else
typealias LoomHostedView = LoomHostView
extension LoomHostView {
    var clipsContent: Bool { get { masksToBounds } set { masksToBounds = newValue } }
}
let wheelNotch = DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, scrollingDeltaY: -1, location: .zero).loomEvent!
#endif

enum UITestBootstrap {
    private static let installed: Void = {
        #if canImport(AppKit)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        TestImages.installSearchAndQuote()
        #else
        TestText.installMeasurement()
        #endif
        TestTheme.scaledOnce
    }()

    static func install() { _ = installed }

    static func window(_ size: CGSize) -> Window {
        #if canImport(AppKit)
        let window = Window(contentRect: CGRect(origin: CGPoint(x: -12000, y: -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
        #else
        return Window(size: size)
        #endif
    }
}
