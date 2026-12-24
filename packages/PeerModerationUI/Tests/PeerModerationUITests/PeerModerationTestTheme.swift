import Foundation
import ColorPalette
import LoomCore
import LoomUI
import PlatformServices; import Colors
import TelegramTheme
import ThemeSettings

enum PeerModerationTestTheme {
    private static let image: LoomImage = {
        let bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        let icon = LoomRaster.image(in: bounds, scale: System.backingScale) { context in
            context.clear(bounds)
            context.setFillColor(PlatformColor.black.cgColor)
            context.fill(bounds.insetBy(dx: 2, dy: 2))
        }!
        return LoomImage(icon, size: bounds.size)
    }()

    private static let installed: Void = {
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in PeerModerationTestTheme.image },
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
