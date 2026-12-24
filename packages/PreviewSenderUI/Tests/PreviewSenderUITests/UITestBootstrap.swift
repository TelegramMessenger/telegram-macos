import AppKit
import ColorPalette
import InputDataUI
import LoomUI; import PlatformServices; import Colors
import TelegramTheme
import ThemeSettings

enum UITestBootstrap {
    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        InputDataUIHooks.install(InputDataUIHooks(
            mainWindow: { fatalError("Unexpected window access") }
        ))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(stubImage()) },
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

    private static func stubImage() -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill()
            rect.fill()
            return true
        }
    }
}
