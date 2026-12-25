import ChatHistoryModel
import ChatUI
import EntertainmentUI
import LoomUI
import Postbox
import SettingsUI
import StarsUI
import TelegramTheme
import UniqueGiftBackground

extension GiftCardsLoom: @retroactive SelectColorGiftCards {}

extension ChatInteraction: @retroactive SelectColorChatPreviewContext {}

extension AppHooks {
    static func installSelectColors() {
        var hooks = SelectColorHooks(
            makeChatPreviewItem: { initialSize, previewContext, message, theme in
                ChatMessagePreview.makeRow(initialSize, entry: previewEntry(message, bubbled: theme.bubbled), interaction: previewContext as! ChatInteraction, presentation: theme)
            },
            makeSelectColorPreviewContext: { context, chatLocation, isLogInteraction, disableSelectAbility, isGlobalSearchMessage in
                return ChatInteraction(chatLocation: chatLocation, context: context, isLogInteraction: isLogInteraction, disableSelectAbility: disableSelectAbility, isGlobalSearchMessage: isGlobalSearchMessage)
            },
            makeGiftCards: { GiftCardsLoom(context: $0, fallback: $1) }
        )
        hooks.allowsGiftResaleListing = { StarsHooks.shared.allowsGiftResaleListing($0) }
        hooks.restrictGiftResaleToStars = { StarsHooks.shared.restrictGiftResaleToStars }
        hooks.giftResellAmount = { $0.resell }
        hooks.giftHasResellStars = { $0.resellStars($1) != nil }
        hooks.makeBuyGiftHeader = { gift, peer, context, onlyTon, buyForSelected in
            return TransferUniqueGiftHeader.region(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: onlyTon), buyForSelected: buyForSelected)
        }
        hooks.profileGiftImage = { status, avatarCenter, avatarSize, defaultHeight, gradientCenter in
            guard let content = UniqueGiftBackgroundContent(emojiStatus: status) else { return nil }
            return UniqueGiftLoomImages.name(content, style: .profile(avatarCenter: avatarCenter, avatarSize: avatarSize, defaultHeight: defaultHeight, gradientCenter: gradientCenter))
        }
        SelectColorHooks.shared = hooks
    }
}
