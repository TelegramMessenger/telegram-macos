import ColorPalette
import Colors
import Foundation
import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings

public enum TestTheme {
    public static let once: Void = install()
    public static let scaledOnce: Void = install(scale: 2)
    public static let systemGlassOnce: Void = install(glass: Platform.current.glass.enabled)

    public static func install(_ palette: ColorPalette = dayClassicPalette, scale: CGFloat? = nil, glass: Bool = false) {
        if let scale {
            System.updateScaleFactor(scale)
            System.liquidGlass = false
        }
        telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: glass), window: nil, animated: false)
    }
}
