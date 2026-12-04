import Cocoa
import AppAnalytics
import ChatHistoryModel
import ColorPalette
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramTheme
import ThemeSettings
import InAppSettings
import LocalAnimations
import TelegramUtils
import ChatModeTypes
import InlineStickerLayer
import LoomUI

public protocol AppearanceDrawnPreview: AnyObject {
    func update(entries: [ChatHistoryEntry], presentation: TelegramPresentationTheme)
    func height(width: CGFloat) -> CGFloat
    func makeControl() -> LoomNativeControl?
}

public protocol AboutInAppLink {
}

public enum AppearanceInAppLink {
    case wallpaper(link: String, context: any AccountContextProtocol, preview: WallpaperPreview)
    case other
}

public enum SettingsSearchInAppLink {
    case instantView(link: String, webpage: TelegramMediaWebpage, anchor: String?)
    case other
}

public protocol SettingsSearchInAppLinkValue: AboutInAppLink {
    var settingsSearchInAppLink: SettingsSearchInAppLink { get }
}

public protocol SettingsPeerInfoController: ViewController {
    var peerId: PeerId { get }
}

public protocol SettingsChatController: ViewController {
    var mode: ChatMode { get }
}

public struct SettingsHooks {
    public var makeDrawnChatPreview: (any AccountContextProtocol, Bool) -> AppearanceDrawnPreview? = { _, _ in nil }
    public var makeThemeChatPreview: (any AccountContextProtocol) -> AppearanceDrawnPreview? = { _ in nil }
    public var makeEditThemeChatPreview: (any AccountContextProtocol) -> AppearanceDrawnPreview? = { _ in nil }
    public let generateThemePreview: (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage
    public let executeInAppLink: (AboutInAppLink) -> Void
    public let resolveInstantViewUrl: (Account, String) -> Signal<SettingsSearchInAppLinkValue, NoError>
    public let instantViewInAppLink: (String, TelegramMediaWebpage, String?) -> SettingsSearchInAppLinkValue
    public let appUpdateStateText: (Any) -> String
    public let appUpdateState: () -> Signal<Any?, NoError>
    public let pushAppUpdate: (MajorNavigationController) -> Void

    public init(generateThemePreview: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage,
                executeInAppLink: @escaping (AboutInAppLink) -> Void,
                resolveInstantViewUrl: @escaping (Account, String) -> Signal<SettingsSearchInAppLinkValue, NoError>,
                instantViewInAppLink: @escaping (String, TelegramMediaWebpage, String?) -> SettingsSearchInAppLinkValue,
                appUpdateStateText: @escaping (Any) -> String,
                appUpdateState: @escaping () -> Signal<Any?, NoError>,
                pushAppUpdate: @escaping (MajorNavigationController) -> Void) {
        self.generateThemePreview = generateThemePreview
        self.executeInAppLink = executeInAppLink
        self.resolveInstantViewUrl = resolveInstantViewUrl
        self.instantViewInAppLink = instantViewInAppLink
        self.appUpdateStateText = appUpdateStateText
        self.appUpdateState = appUpdateState
        self.pushAppUpdate = pushAppUpdate
    }

    private static var _shared: SettingsHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: SettingsHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("SettingsHooks.install must be called before settings screens are used")
        return .placeholder
    }

    public static func install(_ hooks: SettingsHooks) {
        assert(Thread.isMainThread, "SettingsHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = SettingsHooks(generateThemePreview: { _, _, _ in
        generateImage(NSMakeSize(320, 320), rotatedContext: { size, ctx in
            ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        })!
    }, executeInAppLink: { _ in
    }, resolveInstantViewUrl: { _, _ in
        .complete()
    }, instantViewInAppLink: { _, _, _ in
        SettingsSearchPlaceholderInAppLink()
    }, appUpdateStateText: { _ in
        ""
    }, appUpdateState: {
        .single(nil)
    }, pushAppUpdate: { _ in
    })
}

private struct SettingsSearchPlaceholderInAppLink: SettingsSearchInAppLinkValue {
    var settingsSearchInAppLink: SettingsSearchInAppLink {
        return .other
    }
}

public struct SettingsDictatorHooks {
    public var icon: () -> CGImage? = { nil }

    public init() {
    }

    public static var shared = SettingsDictatorHooks()
}
