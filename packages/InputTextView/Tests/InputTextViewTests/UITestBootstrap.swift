#if os(macOS)
import AppKit
import LoomAppKit
#else
import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
#endif
import FoundationUtils; import Colors
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme

enum UITestBootstrap {
    #if os(macOS)
    private static var retained: [NSImage] = []

    private static func prepare() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode", "Icon_Pip_Close"] {
            let image = TestImages.named(name)
            _ = image.setName(name)
            retained.append(image)
        }
    }
    #else
    private static func prepare() { Hosts.prepare() }
    #endif

    private static let installed: Void = {
        prepare()
        System.updateScaleFactor(2)
        System.liquidGlass = false
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { TestImages.icon($0) },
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
}
