import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomUI
import PlatformServices
import TelegramTheme

extension AppHooks {
    static func installMenus(account: @escaping () -> (any AppAccountContext)?) {
        LoomAppMenuHooks.media = LoomMediaControl.menuFactory(nil)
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
        LoomMediaControl.menuIcons.prepare(color: theme.colors.text, scale: System.backingScale.animationScale)
    }
}
