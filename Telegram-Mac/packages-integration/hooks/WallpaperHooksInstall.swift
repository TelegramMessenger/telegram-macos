import Postbox
import FeatureScreensUI
import ChatHistoryModel
import ChatUI
import TelegramTheme

extension ChatLoomAppearancePreview: @retroactive WallpaperChatPreview {
    public func update(messages: [Message], presentation: TelegramPresentationTheme) {
        let entries: [ChatHistoryEntry] = messages.map { message in
            .MessageEntry(message, MessageIndex(message), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
        }
        self.update(entries: entries, presentation: presentation)
    }
}

func installWallpaperUIHooks() {
    WallpaperHooks.install(WallpaperHooks(makeChatPreview: { context in
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context as! AccountContext, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: .wallpaper)
    }, animatedEmojies: { context, emojis in
        return context.diceCache.animatedEmojies(for: emojis)
    }))
}
