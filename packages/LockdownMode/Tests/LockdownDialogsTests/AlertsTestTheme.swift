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
        #if os(macOS)
        _ = NSApplication.shared
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            NSImage(size: CGSize(width: 16, height: 16), flipped: false) { rect in NSColor.black.setFill(); rect.fill(); return true }.setName(name)
        }
        #endif
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()), animated: false)
    }
}
