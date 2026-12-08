import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import ChatHistoryModel
import ColorPalette
import ThemeSettings
import LoomUI

public protocol WallpaperChatPreview: AnyObject {
    func update(entries: [ChatHistoryEntry], presentation: TelegramPresentationTheme)
    func height(width: CGFloat) -> CGFloat
    func makeControl() -> LoomNativeControl?
}

public protocol WallpaperPremiumConfiguration {
    var minChannelCustomWallpaperLevel: Int32 { get }
}

public extension AppAction where Input == String, Output == Void {
    static var wallpaperShareLink: Self { .init("wallpaper.shareLink") }
}

public extension AppAction where Input == Void, Output == any WallpaperPremiumConfiguration {
    static var wallpaperPremiumConfiguration: Self { .init("wallpaper.premiumConfiguration") }
}

public struct WallpaperHooks {
    public let makeChatPreview: (any AccountContextProtocol) -> (any WallpaperChatPreview)?
    public let boostLevelBadgeImage: (String) -> CGImage
    public let generateTheme: (ColorPalette, TelegramTheme?, Bool, CGFloat, ThemeWallpaper, NSSize) -> TelegramPresentationTheme
    public let animatedEmojies: (any AccountContextProtocol, Set<String>) -> Signal<[String: StickerPackItem], NoError>

    public init(makeChatPreview: @escaping (any AccountContextProtocol) -> (any WallpaperChatPreview)?,
                boostLevelBadgeImage: @escaping (String) -> CGImage,
                generateTheme: @escaping (ColorPalette, TelegramTheme?, Bool, CGFloat, ThemeWallpaper, NSSize) -> TelegramPresentationTheme,
                animatedEmojies: @escaping (any AccountContextProtocol, Set<String>) -> Signal<[String: StickerPackItem], NoError> = { _, _ in .single([:]) }) {
        self.makeChatPreview = makeChatPreview
        self.boostLevelBadgeImage = boostLevelBadgeImage
        self.generateTheme = generateTheme
        self.animatedEmojies = animatedEmojies
    }

    private static var _shared: WallpaperHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: WallpaperHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("WallpaperHooks.install must be called before wallpaper screens are used")
        return .placeholder
    }

    public static func install(_ hooks: WallpaperHooks) {
        assert(Thread.isMainThread, "WallpaperHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = WallpaperHooks(makeChatPreview: { _ in nil }, boostLevelBadgeImage: { _ in
        generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
        })!
    }, generateTheme: { _, _, _, _, _, _ in
        theme
    })
}

struct WallpaperPlaceholderPremiumConfiguration: WallpaperPremiumConfiguration {
    var minChannelCustomWallpaperLevel: Int32 = 0
}
