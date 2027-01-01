import AvatarEditorUI
import ChatUI
import FeatureNavigation
import FeatureScreensUI
import PeerInfoUI
import SettingsUI
import TelegramContext
import TelegramEngineBackend
import TelegramTheme

extension PeerInfoSession: @retroactive SettingsPeerInfoController {}

func installSettings() {
    AppActions.register(.chatPreview) { ChatLoomAppearancePreview(context: $0, layout: $1) }
    SettingsHooks.install()
    registerAvatarAppActions()
}

func registerAvatarAppActions() {
    AppActions.register(.featureSelectVideoAvatar) { selectVideoAvatar(context: $0, path: $1.path, localize: $1.caption, signal: $1.signal, confirm: $1.confirm) }
    AppActions.register(.featureShowAvatarConstructor) { context, input in
        presentAvatarConstructor(context: context, for: input.window, photo: input.photo, video: input.video)
    }
}
