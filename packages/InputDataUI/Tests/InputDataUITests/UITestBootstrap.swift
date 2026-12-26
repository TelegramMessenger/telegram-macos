#if os(macOS)
@_exported import AppKit
@_exported import LoomAppKit
@_exported import PlatformLoom
@_exported import PlatformMac
private final class KeyWindow: Window { override var isKeyWindow: Bool { true } }
#else
@_exported import LoomSignalBridge
typealias Window = PortableWindow
extension PortableWindow { func setContentSize(_ size: CGSize) { setFrame(CGRect(origin: origin, size: size), display: true) } }
func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }
#endif
@_exported import Colors
@_exported import FoundationUtils
@_exported import LoomCore
@_exported import LoomUI
@_exported import PlatformServices
@_exported import Strings
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme
import XCTest

enum UITestBootstrap {
    private static let installed: Void = {
        System.updateScaleFactor(2)
        #if os(macOS)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.liquidGlass = false
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode", "Icon_Pip_Close"] {
            let image = TestImages.named(name)
            _ = image.setName(name)
            retained.append(image)
        }
        let image: (TelegramThemeImage) -> LoomImage = { LoomImage(TestImages.theme($0)) }
        #else
        let image: (TelegramThemeImage) -> LoomImage = { _ in LoomImage(pixels(16, 16), size: CGSize(width: 16, height: 16)) }
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: image,
            liteMode: { .standart }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() { _ = installed }

    static func pixels(_ width: Int, _ height: Int) -> LoomPixelImage {
        #if os(macOS)
        return NSImage(size: NSSize(width: width, height: height), flipped: false) { PlatformColor.white.nsColor.setFill(); $0.fill(); return true }.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform()])!
        #else
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4))!
        #endif
    }

    static func event(_ kind: PlatformEventKind, in window: PlatformWindow?, at point: CGPoint = .zero, key: KeyboardKey? = nil, _ text: String = "", _ modifiers: PlatformModifierFlags = []) -> PlatformInputEvent {
        #if os(macOS)
        let flags = NSEvent.ModifierFlags(rawValue: modifiers.rawValue), number = window?.windowNumber ?? 0
        let types: [PlatformEventKind: NSEvent.EventType] = [.rightMouseDown: .rightMouseDown, .mouseMoved: .mouseMoved, .mouseDragged: .leftMouseDragged, .mouseUp: .leftMouseUp]
        guard let key else { return NSEvent.mouseEvent(with: types[kind] ?? .leftMouseDown, location: point, modifierFlags: flags, timestamp: 0, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        return NSEvent.keyEvent(with: .keyDown, location: point, modifierFlags: flags, timestamp: 0, windowNumber: number, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key.rawValue)!
        #else
        let held = [DesktopKeyModifiers.shift, .control, .alt, .meta].filter { modifiers.isSuperset(of: $0.platformFlags) }
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, characters: text, charactersIgnoringModifiers: text, keyPress: key?.rawValue, modifiers: DesktopKeyModifiers(held), location: point)
        #endif
    }

    static func mouse(_ kind: PlatformEventKind, at point: CGPoint, in window: Window) {
        let event = event(kind, in: window, at: point)
        #if os(macOS)
        window.sendEvent(event.native()!)
        #else
        window.sendEvent(event)
        #endif
    }

    static func press(_ key: KeyboardKey, _ text: String = "", _ modifiers: PlatformModifierFlags = [], in window: Window) {
        let event = event(.keyDown, in: window, key: key, text, modifiers)
        #if os(macOS)
        NSApp.sendEvent(event.native()!)
        #else
        window.sendEvent(event)
        #endif
    }

    static func copy(in window: Window) {
        #if os(macOS)
        window.copyFromFirstResponder(window)
        #else
        press(.C, "c", .command, in: window)
        #endif
    }

    static func window(_ width: CGFloat, _ height: CGFloat, x: CGFloat = 0, titled: Bool = false, key: Bool = false) -> Window {
        #if os(macOS)
        let rect = NSRect(x: x, y: 0, width: width, height: height), style: NSWindow.StyleMask = titled ? .titled : .borderless
        let window = key ? KeyWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false) : Window(contentRect: rect, styleMask: style, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        #else
        let window = Window(size: CGSize(width: width, height: height)); window.origin.x = x
        #endif
        return window
    }
}

#if os(macOS)
private var retained: [NSImage] = []

enum TestImages {
    static let catalog = LoomTestFixtures.packages.deletingLastPathComponent().appendingPathComponent("Telegram-Mac/Assets.xcassets")
    static func key(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
    static let index: [String: URL] = {
        var map: [String: URL] = [:]
        let enumerator = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "imageset" { map[key(url.deletingPathExtension().lastPathComponent)] = url }
        }
        return map
    }()
    static func load(_ directory: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["images"] as? [[String: Any]] else { return nil }
        let image = NSImage()
        for entry in entries {
            guard let file = entry["filename"] as? String, let rep = NSImageRep(contentsOf: directory.appendingPathComponent(file)) else { continue }
            let scale = CGFloat(Double((entry["scale"] as? String ?? "1x").dropLast()) ?? 1)
            if !(rep is NSPDFImageRep) { rep.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale) }
            image.addRepresentation(rep); image.size = rep.size
        }
        return image.representations.isEmpty ? nil : image
    }
    static func named(_ name: String) -> NSImage { index[key(name)].flatMap(load) ?? stub(name) }
    static func theme(_ value: TelegramThemeImage) -> NSImage {
        let name = key(String(describing: value))
        return (index[name] ?? index[name + "color"]).flatMap(load) ?? stub(name)
    }
    static func stub(_ name: String) -> NSImage {
        let hash = name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }, offset = CGFloat((hash & 0x7fffffff) % 12)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill(); NSRect(x: offset, y: 0, width: 4, height: rect.height).fill(); return true
        }
    }
}
#endif

enum LoomTestFixtures {
    static var packages: URL {
        var path = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { path.deleteLastPathComponent() }
        return path
    }
    static func bundle(at url: URL, id: String, binary: Data, source: String? = nil) throws -> Bundle {
        let resources = url.appendingPathComponent("Contents/Resources/Loom")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "test.loom.\(UUID().uuidString)", "CFBundlePackageType": "BNDL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        try binary.write(to: resources.appendingPathComponent("\(id).loomb"))
        if let source { try Data(source.utf8).write(to: resources.appendingPathComponent("\(id).loom")) }
        return try XCTUnwrap(Bundle(url: url))
    }
}
