import FeatureNavigation
import AvatarEditorUI
import ChatCore
import ChatModeTypes
import ChatUI
import FeatureScreensUI
import InputDataUI
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

extension PeerInfoSession: @retroactive SettingsPeerInfoController {}

func installSettings() {
    SettingsHooks.themePreviewPNG = { Platform.current.pngData(AppTheme.preview($0, wallpaper: $1, backgroundMode: $2)) }
    AppActions.register(.chatPreview) { ChatLoomAppearancePreview(context: $0, layout: $1) }
    SettingsHooks.install()
    registerAvatarAppActions()
}

extension LoomAppDataAccountHooks {
    mutating func connectSettingsPages(_: any AppAccountContext) {
        nightModeChanged = SettingsUI.nightModeChanged
    }
}

func registerAvatarAppActions() {
    AppActions.register(.featureSelectVideoAvatar) { selectVideoAvatar(context: $0, path: $1.path, localize: $1.caption, signal: $1.signal, confirm: $1.confirm) }
    AppActions.register(.featureShowAvatarConstructor) { context, input in
        presentAvatarConstructor(context: context, for: input.window) { makeAvatarVideo($0, updatePhoto: input.photo, updateVideo: input.video) }
    }
}
