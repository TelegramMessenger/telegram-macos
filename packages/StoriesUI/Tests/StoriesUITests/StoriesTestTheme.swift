import ColorPalette
import Colors
import Foundation
import LoomSignalBridge; import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings

enum StoriesTestTheme {
    private static let installed: Void = {
        let pixels = PlatformPixels(premultipliedRGBA: Data((0 ..< 24 * 24).flatMap { _ in [0, 0, 0, 255] as [UInt8] }))
        let image = LoomImage(PlatformImage(width: 24, height: 24, pixels: pixels)!.cgImage!, size: CGSize(width: 24, height: 24))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() { Hosts.prepare(); installed }
}
