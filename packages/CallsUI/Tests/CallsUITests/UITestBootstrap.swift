import ColorPalette
import Foundation
import InAppSettings
import LoomUI
import TelegramTheme
import ThemeSettings

enum UITestBootstrap {
    private static let installed: Void = {
        let image = LoomImage(size: CGSize(width: 16, height: 16))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            liteMode: { .standart }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
