import AppKit
import LoomAppKit; import FoundationUtils; import Colors
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramCoreBackend
import TelegramTheme
import TelegramUtils

enum UITestBootstrap {
    private static var retained: [NSImage] = []

    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            let image = TestImages.named(name)
            _ = image.setName(name)
            retained.append(image)
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { LoomImage(TestImages.theme($0)) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }))
        ChatActivityPresentation.resolver = resolveChatActivity
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
