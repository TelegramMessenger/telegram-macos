import Foundation
import ColorPalette
import LoomUI
import TelegramTheme
import ThemeSettings

enum UITestBootstrap {
    private static let installed: Void = {
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
