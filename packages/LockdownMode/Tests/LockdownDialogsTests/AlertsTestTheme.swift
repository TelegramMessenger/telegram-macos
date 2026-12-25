#if os(macOS)
import AppKit
#endif
import ColorPalette
import Foundation
import LoomUI
import TelegramTheme

enum AlertsTestTheme {
    static func installIfNeeded() {
        guard !(presentation is TelegramPresentationTheme) else { return }
        let size = CGSize(width: 16, height: 16)
        #if os(macOS)
        _ = NSApplication.shared
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            NSImage(size: size, flipped: false) { rect in NSColor.black.setFill(); rect.fill(); return true }.setName(name)
        }
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(size: size) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { setDefaultTheme(for: $0) },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()), animated: false)
    }
}
