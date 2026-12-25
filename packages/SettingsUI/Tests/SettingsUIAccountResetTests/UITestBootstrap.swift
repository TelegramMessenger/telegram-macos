#if os(macOS)
@_exported import AppKit
@_exported import LoomAppKit
#else
@_exported import LoomSignalBridge
typealias Window = PortableWindow
#endif
@_exported import Colors
@_exported import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import Strings
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme
@testable import SettingsUI

enum UITestBootstrap {
    private static let installed: Void = {
        System.updateScaleFactor(2)
        #if os(macOS)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.liquidGlass = false
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            let image = TestImages.named(name)
            _ = image.setName(name)
            retained.append(image)
        }
        let image: (TelegramThemeImage) -> LoomImage = { LoomImage(TestImages.theme($0)) }
        #else
        let image: (TelegramThemeImage) -> LoomImage = { _ in LoomImage(LoomPixelImage(width: 16, height: 16, bytesPerRow: 64, pixels: [UInt8](repeating: 255, count: 1024))!, size: CGSize(width: 16, height: 16)) }
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: image,
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }

    static func press(_ key: KeyboardKey, _ text: String = "", _ modifiers: PlatformModifierFlags = [], in window: Window) {
        #if os(macOS)
        let event = SettingsTestEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key.rawValue) as! SettingsTestEvent
        event.target = window
        window.sendEvent(event)
        #else
        let held = [DesktopKeyModifiers.shift, .control, .alt, .meta].filter { modifiers.isSuperset(of: $0.platformFlags) }
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, characters: text, charactersIgnoringModifiers: text, keyPress: key.rawValue, modifiers: DesktopKeyModifiers(held), location: .zero))
        #endif
    }

    static func window(_ width: CGFloat, _ height: CGFloat) -> Window {
        #if os(macOS)
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        #else
        let window = Window(size: CGSize(width: width, height: height))
        #endif
        return window
    }
}

func settingsTestWindow() -> Window {
    #if os(macOS)
    _ = NSApplication.shared
    let window = KeyWindow(contentRect: NSRect(x: -19000, y: 0, width: 240, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.orderBack(nil)
    #else
    let window = UITestBootstrap.window(240, 100)
    #endif
    return window
}

#if os(macOS)
private var retained: [NSImage] = []

private final class KeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

final class SettingsTestEvent: NSEvent {
    weak var target: Window?
    override var window: NSWindow? { target }
}

enum TestImages {
    static let catalog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Telegram-Mac/Assets.xcassets")

    static func key(_ value: String) -> String {
        return value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static let index: [String: URL] = {
        var map: [String: URL] = [:]
        let enumerator = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "imageset" {
                map[key(url.deletingPathExtension().lastPathComponent)] = url
            }
        }
        return map
    }()

    static func load(_ directory: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["images"] as? [[String: Any]] else {
            return nil
        }
        let image = NSImage()
        for entry in entries {
            guard let file = entry["filename"] as? String, let rep = NSImageRep(contentsOf: directory.appendingPathComponent(file)) else {
                continue
            }
            let scale = CGFloat(Double((entry["scale"] as? String ?? "1x").dropLast()) ?? 1)
            if !(rep is NSPDFImageRep) {
                rep.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
            }
            image.addRepresentation(rep)
            image.size = rep.size
        }
        return image.representations.isEmpty ? nil : image
    }

    static func named(_ name: String) -> NSImage {
        return index[key(name)].flatMap(load) ?? stub(name)
    }

    static func theme(_ value: TelegramThemeImage) -> NSImage {
        let name = key(String(describing: value))
        return (index[name] ?? index[name + "color"]).flatMap(load) ?? stub(name)
    }

    static func stub(_ name: String) -> NSImage {
        let hash = name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        let offset = CGFloat((hash & 0x7fffffff) % 12)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill()
            NSRect(x: offset, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }
}
#endif
