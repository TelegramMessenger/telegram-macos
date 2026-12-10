import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import WallpaperUI
import ChatHistoryModel
import ChatUI
import ColorPalette
import InAppSettings
import ThemeSettings
import TelegramTheme
import FeatureBadgeArtwork
import DiceCache

extension ChatLoomAppearancePreview: @retroactive WallpaperChatPreview {
    public func update(messages: [Message], presentation: TelegramPresentationTheme) {
        let entries: [ChatHistoryEntry] = messages.map { message in
            .MessageEntry(message, MessageIndex(message), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
        }
        self.update(entries: entries, presentation: presentation)
    }
}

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
