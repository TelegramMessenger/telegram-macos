import AppKit
import ColorPalette
import LoomUI; import PlatformServices; import Colors
import TelegramTheme
import ThemeSettings

enum NewsTestTheme {
    private static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 24, height: 24))
        image.lockFocus()
        PlatformColor.black.nsColor.setFill()
        NSRect(x: 2, y: 2, width: 20, height: 20).fill()
        image.unlockFocus()
        return image
    }()

    private static let installed: Void = {
        _ = NSApplication.shared
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(NewsTestTheme.image) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
