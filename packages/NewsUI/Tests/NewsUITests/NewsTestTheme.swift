import ColorPalette
import Foundation
import LoomUI
import TelegramTheme
import ThemeSettings

enum NewsTestTheme {
    private static let installed: Void = {
        let image = LoomImage(size: CGSize(width: 24, height: 24))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            liteMode: { .standart }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
