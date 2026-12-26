#if os(macOS)
import AppKit
#endif
import ColorPalette
import Foundation
import InAppSettings
import LoomUI; import Colors
import TelegramTheme
import ThemeSettings

enum HostedRowsTestBootstrap {
    private static let installed: Void = {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.accessory)
        #endif
        System.updateScaleFactor(2)
        System.liquidGlass = false
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(size: CGSize(width: 16, height: 16)) },
            liteMode: { .standart }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
