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
import ThemeTestSupport
@testable import SettingsUI

enum UITestBootstrap {
    private static let installed: Void = {
        System.updateScaleFactor(2)
        #if os(macOS)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.liquidGlass = false
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] { TestImages.install(name) }
        let image: (TelegramThemeImage) -> LoomImage = { LoomImage(TestImages.theme($0)) }
        #else
        let image: (TelegramThemeImage) -> LoomImage = { _ in LoomImage(LoomPixelImage(width: 16, height: 16, bytesPerRow: 64, pixels: [UInt8](repeating: 255, count: 1024))!, size: CGSize(width: 16, height: 16)) }
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: image,
            liteMode: { .standart }))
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
private final class KeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

final class SettingsTestEvent: NSEvent {
    weak var target: Window?
    override var window: NSWindow? { target }
}
#endif
