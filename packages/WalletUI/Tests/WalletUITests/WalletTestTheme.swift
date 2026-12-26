import ColorPalette
import Foundation
import LoomCore
import LoomUI; import Colors
import TelegramTheme
import ThemeSettings

enum WalletTestTheme {
    private static let installed: Void = {
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
