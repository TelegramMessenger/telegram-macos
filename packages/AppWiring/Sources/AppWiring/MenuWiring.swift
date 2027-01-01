import InputDataUI
import LocalAnimations
import LoomApp
import LoomUI
import PlatformServices; import StoriesUI
import TelegramTheme

extension AppHooks {
    static func installMenus(account: @escaping () -> (any AppAccountContext)?) {
        prepareMenuIcons()
        let media = LoomMediaControl.menuFactory(nil)
        LoomAppMenuHooks.media = media
        LoomAppMenuHooks.customPresenter = { menu, options in
            guard let event = options.event, let anchor = options.anchor else { return false }
            return StoryVolumeLoomMenu.present(menu, event: event, for: anchor, media: media)
        }
        LoomAppMenuHooks.hasIcon = { LocalAnimatedSticker(rawValue: $0) != nil }
        LoomAppMenuHooks.images = { view in
            guard let context = (LoomScreenController.account(of: view) as? any AppAccountContext) ?? account() else { return nil }
            return loomNamedPictures([]) { [weak context] id, size, tint in
                guard let context, let fileId = Int64(id) else { return nil }
                return LoomFrameEmoji(fileId, size: size, ink: PlatformColor(tint), context: context)
            }
        }
    }

    public static func prepareMenuIcons() {
        if LoomFrames.source == nil { EngineFrames.install() }
        FrameSource.shared?.resolve("menu", LoomMediaControl.menuIcons.resolve)
    }
}
