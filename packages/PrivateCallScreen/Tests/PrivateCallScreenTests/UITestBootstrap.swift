import AppKit
import TGUIKit
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme

enum UITestBootstrap {
    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        _ = TestStrings.loaded
        TestImages.registerNamedImages()
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { TestImages.stub(String(describing: $0)) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) },
            chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme },
            liveStreamBadgeColor: { .systemRed }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}

private enum TestImages {
    private static let namedImages: [NSImage] = ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand"].map { name in
        if let image = NSImage(named: name) {
            return image
        }
        let image = stub(name)
        image.setName(name)
        return image
    }

    static func registerNamedImages() {
        _ = namedImages
    }

    static func stub(_ name: String) -> NSImage {
        let hash = name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        let offset = CGFloat((hash & 0x7fffffff) % 12)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            NSRect(x: offset, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }
}
