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
        #else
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
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
