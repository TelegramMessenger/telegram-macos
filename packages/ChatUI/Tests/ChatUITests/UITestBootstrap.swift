import AppKit
import InstantPageRendering
import LoomAppKit; import FoundationUtils; import Colors
import LoomCore
import LoomUI
import ColorPalette
import ThemeSettings
import TelegramTheme
import ChatHistoryModel
import ChatUI
@testable import InputDataUI

enum UITestBootstrap {
    private static var retained: [NSImage] = []
    static func window(size: CGSize = .zero, deferred: Bool = true) -> Window {
        Window(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: deferred)
    }

    private static let inputWindow: Window = {
        let window = UITestBootstrap.window()
        window.isReleasedWhenClosed = false
        return window
    }()

    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        ChatUIHooks.install(.placeholder)
        ChatHistoryModelHooks.install(.placeholder)
        if InputDataUIHooks.current == nil {
            InputDataUIHooks.install(.init(mainWindow: { inputWindow }))
        }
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
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { _, _, _, _, _ in
            let size = CGSize(width: 20, height: 16)
            let image = NSImage(size: size, flipped: false) { rect in
                PlatformColor.black.nsColor.setFill()
                rect.fill()
                return true
            }
            return InstantPageMathRenderResult(image: LoomImage(image), size: size, width: size.width, ascent: 12, descent: 4)
        }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func page() -> LoomScreenController {
        install()
        return try! LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    static func install() {
        _ = installed
    }
}
