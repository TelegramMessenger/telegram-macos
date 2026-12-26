#if os(macOS)
@_exported import AppKit
@_exported import LoomAppKit
#else
@_exported import LoomSignalBridge
typealias Window = PortableWindow
#endif
import UITestSupport
@_exported import Colors
@_exported import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import Strings
import InAppSettings
import TelegramTheme
import ThemeTestSupport
@testable import SettingsUI

enum UITestBootstrap {
    private static let installed: Void = {
        #if os(macOS)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        TestImages.installSearchAndQuote()
        #endif
        TestTheme.scaledOnce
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
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, characters: text, charactersIgnoringModifiers: text, keyPress: key.rawValue, modifiers: .holding(modifiers), location: .zero))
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
