import Foundation
import ColorPalette
import LoomUI
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import ThemeSettings

enum UITestBootstrap {
    private static let installed: Void = {
        System.updateScaleFactor(2)
        System.liquidGlass = false
        let image = LoomImage(size: CGSize(width: 16, height: 16))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            liteMode: { .standart }))
        ChatActivityPresentation.resolver = resolveChatActivity
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
