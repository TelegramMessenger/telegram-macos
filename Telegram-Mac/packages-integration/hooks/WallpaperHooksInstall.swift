import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import WallpaperUI
import ChatHistoryModel
import ChatUI
import ColorPalette
import ThemeSettings
import TelegramTheme
import DiceCache

extension ChatLoomAppearancePreview: @retroactive WallpaperChatPreview {}

extension PremiumConfiguration: WallpaperPremiumConfiguration {

}

func installWallpaperUIHooks() {
    WallpaperHooks.install(WallpaperHooks(makeChatPreview: { context in
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context as! AccountContext, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: .wallpaper)
    }, boostLevelBadgeImage: { text in
        return generateDisclosureActionBoostLevelBadgeImage(text: text)
    }, generateTheme: { palette, cloudTheme, bubbled, fontSize, wallpaper, backgroundSize in
        return generateTheme(palette: palette, cloudTheme: cloudTheme, bubbled: bubbled, fontSize: fontSize, wallpaper: wallpaper, backgroundSize: backgroundSize)
    }, animatedEmojies: { context, emojis in
        return context.diceCache.animatedEmojies(for: emojis)
    }))
}
