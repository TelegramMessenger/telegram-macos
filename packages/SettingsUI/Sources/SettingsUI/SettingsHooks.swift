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
import LoomUI
import PlatformServices

func settingsProfile(_ controller: LoomScreenHost) -> SettingsPeerInfoController? {
    let binding: AnyObject? = (controller as? LoomScreenController)?.hostObject("peerinfo.root")
    return binding as? SettingsPeerInfoController
}

public protocol SettingsPeerInfoController: AnyObject {
    var peerId: PeerId { get }
}

public enum SettingsHooks {
    public static var themePreviewPNG: (ColorPalette, Wallpaper, TableBackgroundMode) -> Data? = { _, _, _ in nil }

    public static func install() {
        AppActions.register(.featurePeerColors) { settingsPeerColorsLabelValue(peer: $1?._asPeer(), context: $0) }
        AppActions.register(.featurePickAccountAvatar) { ProfileMedia.pickAccountAvatar(context: $0, call: $1.call, kind: $1.kind, videoTitle: $1.videoTitle) }
    }
}
