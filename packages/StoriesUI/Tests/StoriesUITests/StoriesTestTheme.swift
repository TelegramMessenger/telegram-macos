import ColorPalette
import Colors
import Foundation
import LoomSignalBridge; import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings

enum StoriesTestTheme {
    private static let installed: Void = {
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() { Hosts.prepare(); installed }
}
