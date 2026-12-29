import ChatUI
import Foundation
import Postbox
import SettingsUI
import StarsUI
import TelegramCore

extension GiftCardsLoom: @retroactive SelectColorGiftCards {}

extension AppHooks {
    static func installSelectColors() {
        SelectColorHooks.makeChatPreviewItem = { width, context, message, theme, gradient in
            let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true, isGlobalSearchMessage: true)
            interaction.getGradientOffsetRect = gradient
            return ChatMessagePreview.makeRow(CGSize(width: width, height: 0), entry: ChatLoomAppearancePreview.entry(EngineMessage(message), bubbled: theme.bubbled), interaction: interaction, presentation: theme)
        }
        SelectColorHooks.makeGiftCards = { GiftCardsLoom(context: $0, fallback: $1) }
        SelectColorHooks.makeBuyGiftHeader = { gift, peer, context, onlyTon, buyForSelected in
            TransferUniqueGiftHeader.region(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: onlyTon), buyForSelected: buyForSelected)
        }
    }
}
