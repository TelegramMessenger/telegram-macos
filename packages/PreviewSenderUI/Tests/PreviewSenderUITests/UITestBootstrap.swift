import AppKit
import ColorPalette
import TGUIKit
import TelegramTheme
import ThemeSettings

enum UITestBootstrap {
    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in stubImage() },
            icons: { generateIcons(from: $0, bubbled: $1) },
            chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) },
            chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme },
            liveStreamBadgeColor: { .systemRed }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }

    private static func stubImage() -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
    }
}
