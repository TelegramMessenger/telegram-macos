#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import Colors
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme
import LoomCore
import LoomUI

enum UITestBootstrap {
    private static let installed: Void = {
        System.updateScaleFactor(2)
        _ = TestStrings.loaded
        #if canImport(AppKit)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.liquidGlass = false
        TestImages.registerNamedImages()
        let image: (TelegramThemeImage) -> LoomImage = { LoomImage(TestImages.stub(String(describing: $0))) }
        #else
        let pixels = [UInt8](repeating: 255, count: 1024)
        let blank = LoomPixelImage(width: 16, height: 16, bytesPerRow: 64, pixels: pixels)!
        let image: (TelegramThemeImage) -> LoomImage = { _ in LoomImage(blank, size: CGSize(width: 16, height: 16)) }
        LoomStandardLibrary.environmentQueries["text.measure"] = { args, _ in
            let width = Double(args.first?.text.count ?? 0) * 7
            return .list([.double(width), .double(16), .int(1)])
        }
        LoomStandardLibrary.environmentQueries["text.clusters"] = { args, _ in
            let text = args.first?.text ?? ""
            let clusters: [Value] = text.enumerated().map { index, character in
                let fields: [String: Value] = ["index": .int(index), "text": .string(String(character)), "font": .string("Emoji")]
                return .record(fields)
            }
            return .list(clusters)
        }
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: image,
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
