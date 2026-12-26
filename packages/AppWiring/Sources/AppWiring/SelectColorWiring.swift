import ChatHistoryModel
import ChatUI
import Foundation
import Postbox
import SettingsUI
import StarsUI

extension GiftCardsLoom: @retroactive SelectColorGiftCards {}

extension AppHooks {
    static func installSelectColors() {
        SelectColorHooks.shared = SelectColorHooks(
            makeChatPreviewItem: { width, context, message, theme, gradient in
                let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true, isGlobalSearchMessage: true)
                interaction.getGradientOffsetRect = gradient
                return ChatMessagePreview.makeRow(CGSize(width: width, height: 0), entry: previewEntry(message, bubbled: theme.bubbled), interaction: interaction, presentation: theme)
            },
            makeGiftCards: { GiftCardsLoom(context: $0, fallback: $1) },
            restrictGiftResaleToStars: { StarsHooks.shared.restrictGiftResaleToStars },
            makeBuyGiftHeader: { gift, peer, context, onlyTon, buyForSelected in
                TransferUniqueGiftHeader.region(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: onlyTon), buyForSelected: buyForSelected)
            }
        )
    }
}
