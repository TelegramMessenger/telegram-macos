#if os(macOS)
import AppKit
import LoomAppKit
#else
import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
#endif
import UITestSupport
import FoundationUtils; import Colors
import TelegramTheme
import ThemeTestSupport

enum UITestBootstrap {
    #if os(macOS)
    private static func prepare() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        TestImages.installSearchAndQuote()
        TestImages.install("Icon_Pip_Close")
    }
    #else
    private static func prepare() { Hosts.prepare() }
    #endif

    private static let installed: Void = {
        prepare()
        TestTheme.scaledOnce
    }()

    static func install() {
        _ = installed
    }
}
