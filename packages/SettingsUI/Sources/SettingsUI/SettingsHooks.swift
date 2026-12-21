import QuartzCore
import InputDataUI
import ColorPalette
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import ThemeSettings
import ChatModeTypes
import LoomCore
import LoomUI

public protocol SettingsAvatarVideoLayer: LoomHostedLayer {
    func seekToStart()
}

public protocol AppearanceDrawnPreview: AnyObject {
    func update(messages: [Message], bubbled: Bool, presentation: TelegramPresentationTheme)
    func height(width: CGFloat) -> CGFloat
    func makeControl() -> LoomNativeControl?
}

public protocol AboutInAppLink {
}

public enum AppearanceInAppLink {
    case wallpaperSlug(String, WallpaperSettings)
    case other
}

public enum SettingsSearchInAppLink {
    case instantView(link: String, webpage: TelegramMediaWebpage, anchor: String?)
    case other
}

public protocol SettingsSearchInAppLinkValue: AboutInAppLink {
    var settingsSearchInAppLink: SettingsSearchInAppLink { get }
}

func settingsProfile(_ controller: LoomScreenHost) -> SettingsPeerInfoController? {
    let binding: NSObject? = (controller as? LoomScreenController)?.hostObject("peerinfo.root")
    return binding as? SettingsPeerInfoController
}

public protocol SettingsPeerInfoController: AnyObject {
    var peerId: PeerId { get }
}

public protocol SettingsChatController: AnyObject {
    var mode: ChatMode { get }
}

public struct SettingsHooks {
    public var makeDrawnChatPreview: (any AccountContextProtocol, Bool) -> AppearanceDrawnPreview? = { _, _ in nil }
    public var makeThemeChatPreview: (any AccountContextProtocol, Bool) -> AppearanceDrawnPreview? = { _, _ in nil }
    public var makeStatusOverlayEffect: (any AccountContextProtocol, String, CGSize) -> LoomOverlayEffect? = { _, _, _ in nil }
    public var makeAvatarVideoLayer: (any AccountContextProtocol, TelegramMediaImage.VideoRepresentation, String) -> (any SettingsAvatarVideoLayer)? = { _, _, _ in nil }
    public var importWallpaperImage: (Account, Data) -> Signal<[TelegramMediaImageRepresentation]?, NoError> = { _, _ in .single(nil) }
    public let themePreviewPNG: (ColorPalette, Wallpaper, TableBackgroundMode) -> Data?
    public let executeInAppLink: (AboutInAppLink) -> Void
    public let resolveInstantViewUrl: (Account, String) -> Signal<SettingsSearchInAppLinkValue, NoError>
    public let instantViewInAppLink: (String, TelegramMediaWebpage, String?) -> SettingsSearchInAppLinkValue
    public let appUpdateState: () -> Signal<Value?, NoError>
    public let makeAppUpdate: () -> LoomScreenHost?

    public init(themePreviewPNG: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> Data?,
                executeInAppLink: @escaping (AboutInAppLink) -> Void,
                resolveInstantViewUrl: @escaping (Account, String) -> Signal<SettingsSearchInAppLinkValue, NoError>,
                instantViewInAppLink: @escaping (String, TelegramMediaWebpage, String?) -> SettingsSearchInAppLinkValue,
                appUpdateState: @escaping () -> Signal<Value?, NoError>,
                makeAppUpdate: @escaping () -> LoomScreenHost?) {
        self.themePreviewPNG = themePreviewPNG
        self.executeInAppLink = executeInAppLink
        self.resolveInstantViewUrl = resolveInstantViewUrl
        self.instantViewInAppLink = instantViewInAppLink
        self.appUpdateState = appUpdateState
        self.makeAppUpdate = makeAppUpdate
    }

    private static var _shared: SettingsHooks?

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

    public static let placeholder = SettingsHooks(themePreviewPNG: { _, _, _ in
        nil
    }, executeInAppLink: { _ in
    }, resolveInstantViewUrl: { _, _ in
        .complete()
    }, instantViewInAppLink: { _, _, _ in
        SettingsSearchPlaceholderInAppLink()
    }, appUpdateState: {
        .single(nil)
    }, makeAppUpdate: {
        nil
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
