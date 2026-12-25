#if canImport(AppKit)
@_exported import AppKit
@_exported import LoomAppKit
#else
@_exported import LoomSignalBridge
typealias Window = PortableWindow
#endif
import ColorPalette
import InAppSettings
import Colors
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings

#if canImport(AppKit)
typealias LoomHostedView = NSView
extension NSView {
    var clipsContent: Bool { get { layer?.masksToBounds == true || layer?.mask != nil } set { layer?.masksToBounds = newValue } }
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
    #if canImport(AppKit)
    private static var retained: [NSImage] = []
    #endif
    private static let installed: Void = {
        #if canImport(AppKit)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        #endif
        System.updateScaleFactor(2)
        System.liquidGlass = false
        #if canImport(AppKit)
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            let image = stub(name)
            _ = image.setName(name)
            retained.append(image)
        }
        #else
        let texts = LoomUIContext(theme: .light, localize: { $0 }).makeEnvironment() as? LoomSpanTextLayout
        for name in ["text.measure", "text.size"] {
            LoomStandardLibrary.environmentQueries[name] = { args, environment in
                (environment as? LoomSpanTextLayout ?? texts).flatMap { LoomTextMeasure.hostMeasurement(name, args, layout: $0) } ?? .null
            }
        }
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { stubImage(String(describing: $0)) }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() { _ = installed }

    private static func stubOffset(_ name: String) -> CGFloat {
        CGFloat((name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) } & 0x7fffffff) % 12)
    }

    #if canImport(AppKit)
    private static func stub(_ name: String) -> NSImage {
        let offset = stubOffset(name)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill()
            NSRect(x: offset, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }

    private static func stubImage(_ name: String) -> LoomImage { LoomImage(stub(name)) }
    #else
    private static func stubImage(_ name: String) -> LoomImage {
        let side = 16, from = Int(stubOffset(name))
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in from..<min(side, from + 4) { pixels[(y * side + x) * 4 + 3] = 255 }
        }
        return LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: pixels).map { LoomImage($0) } ?? LoomImage(size: CGSize(width: side, height: side))
    }
    #endif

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
