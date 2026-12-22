import Cocoa; import XCTest
import ColorPalette
import LoomAppKit; import Colors
import TelegramTheme
import ThemeSettings

enum StoriesTestTheme {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 24, height: 24))
        image.lockFocus()
        PlatformColor.black.nsColor.setFill()
        NSRect(x: 2, y: 2, width: 20, height: 20).fill()
        image.unlockFocus()
        return image
    }()

    private static let installed: Void = {
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(StoriesTestTheme.image) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() {
        _ = (NSApplication.shared, installed)
    }
}

extension XCTestCase {
    @discardableResult func show(_ view: NSView, style: NSWindow.StyleMask = .titled) -> NSWindow {
        let window = NSWindow(contentRect: view.bounds, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock { window.contentView = nil; window.close() }
        return window
    }
}
