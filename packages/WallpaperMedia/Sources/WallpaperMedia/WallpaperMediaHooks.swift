import Cocoa
import ColorPalette
import SwiftSignalKit
import TelegramMediaImages
import TGUIKit
import ThemeSettings

public struct WallpaperMediaHooks {
    public let themePreview: (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage
    public let drawBackground: (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void
    public let wallpaperSVGMetadata: (Data, CGSize, @escaping (Data?) -> Void) -> Disposable

    public init(
        themePreview: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage,
        drawBackground: @escaping (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void,
        wallpaperSVGMetadata: @escaping (Data, CGSize, @escaping (Data?) -> Void) -> Disposable = { _, _, completion in
            completion(nil)
            return EmptyDisposable
        }
    ) {
        self.themePreview = themePreview
        self.drawBackground = drawBackground
        self.wallpaperSVGMetadata = wallpaperSVGMetadata
    }

    private static var installed: WallpaperMediaHooks?

    public static var shared: WallpaperMediaHooks {
        guard let hooks = installed else {
            fatalError("WallpaperMediaHooks.install must be called before wallpaper rendering is used")
        }
        return hooks
    }

    public static func install(_ hooks: WallpaperMediaHooks) {
        installed = hooks
        #if DEBUG
        MediaUtilsGoldenLab.drawBuiltinWallpaper = { arguments, data, scale in
            drawSettingsBuiltinWallpaperImage(arguments: arguments, data: data, scale: scale)
        }
        #endif
    }
}
