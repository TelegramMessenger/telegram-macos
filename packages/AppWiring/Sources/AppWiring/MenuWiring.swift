import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomUI
import PlatformServices; import StoriesUI
import TelegramTheme

extension AppHooks {
    static func installMenus(account: @escaping () -> (any AppAccountContext)?) {
        let media = LoomMediaControl.menuFactory(nil)
        LoomAppMenuHooks.media = media
        LoomAppMenuHooks.customPresenter = { menu, options in
            guard let event = options.event, let anchor = options.anchor else { return false }
            return StoryVolumeLoomMenu.present(menu, event: event, for: anchor, media: media) || StoryViewerLoomMenus.present(menu, event: event, for: anchor, media: media)
        }
        LoomAppMenuHooks.hasIcon = { LocalAnimatedSticker(rawValue: $0) != nil }
        LoomAppMenuHooks.images = { view in
            guard let context = (LoomScreenController.account(of: view) as? any AppAccountContext) ?? account() else { return nil }
            let images = LoomImagePipeline()
            images.inlineMediaFactory = { [weak context] id, size, tint in
                context.flatMap { LoomAnimatedEmoji.make(id, size: size, tint: tint, context: $0, animated: true) }
            }
            return images
        }
    }

    public static func prepareMenuIcons() {
        if LoomFrames.source == nil { EngineFrames.install() }
        LoomMediaControl.menuIcons.prepare(color: theme.colors.text, scale: System.backingScale.animationScale)
    }
}
