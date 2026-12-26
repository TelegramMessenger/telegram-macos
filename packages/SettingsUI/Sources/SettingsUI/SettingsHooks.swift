import Foundation
import InputDataUI
import ColorPalette
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import ThemeSettings
import ChatModeTypes
import LoomCore
import LoomUI
import PlatformServices

public protocol SettingsAvatarVideoLayer: LoomHostedLayer {
    func seekToStart()
}

public protocol AppearanceDrawnPreview: AnyObject {
    func update(messages: [Message], bubbled: Bool, presentation: TelegramPresentationTheme)
    func height(width: Double) -> Double
    func makeControl() -> LoomNativeControl?
}

func settingsProfile(_ controller: LoomScreenHost) -> SettingsPeerInfoController? {
    let binding: AnyObject? = (controller as? LoomScreenController)?.hostObject("peerinfo.root")
    return binding as? SettingsPeerInfoController
}

public protocol SettingsPeerInfoController: AnyObject {
    var peerId: PeerId { get }
}

public enum SettingsHooks {
    public static var makeDrawnChatPreview: (any AccountContextProtocol, Bool) -> AppearanceDrawnPreview? = { _, _ in nil }
    public static var makeThemeChatPreview: (any AccountContextProtocol, Bool) -> AppearanceDrawnPreview? = { _, _ in nil }
    public static var makeAvatarVideoLayer: (any AccountContextProtocol, TelegramMediaImage.VideoRepresentation, String) -> (any SettingsAvatarVideoLayer)? = { _, _, _ in nil }
    public static var importWallpaperImage: (Account, Data) -> Signal<[TelegramMediaImageRepresentation]?, NoError> = { _, _ in .single(nil) }
    public static var themePreviewPNG: (ColorPalette, Wallpaper, TableBackgroundMode) -> Data? = { _, _, _ in nil }
    public static var appUpdateState: () -> Signal<Value?, NoError>? = { nil }

    public static func install() {
        AppActions.register(.featurePeerColors) { settingsPeerColorsLabelValue(peer: $1, context: $0) }
    }
}
