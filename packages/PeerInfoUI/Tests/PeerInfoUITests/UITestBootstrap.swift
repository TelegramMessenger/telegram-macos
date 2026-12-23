import AppKit
import ColorPalette
import InAppSettings
import LoomAppKit; import Colors
import TelegramTheme
import ThemeSettings

enum UITestBootstrap {
    private static var retained: [NSImage] = []
    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            let image = stub(name)
            _ = image.setName(name)
            retained.append(image)
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { LoomImage(stub(String(describing: $0))) }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() { _ = installed }

    private static func stub(_ name: String) -> NSImage {
        let offset = CGFloat((name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) } & 0x7fffffff) % 12)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill()
            NSRect(x: offset, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }
}
