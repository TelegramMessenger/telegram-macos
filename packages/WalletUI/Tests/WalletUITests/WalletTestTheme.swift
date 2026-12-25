import ColorPalette
import Foundation
import LoomCore
import LoomUI; import Colors
import TelegramTheme
import ThemeSettings

enum WalletTestTheme {
    private static let image: LoomImage = {
        var drawing = LoomPictureDrawing(size: CGSize(width: 24, height: 24), space: deviceColorSpace)
        drawing.fill(drawing.bounds.insetBy(dx: 2, dy: 2), PlatformColor.black.cgColor)
        return LoomImage(drawing.image()!, size: drawing.bounds.size)
    }()

    private static let installed: Void = {
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in WalletTestTheme.image },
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
