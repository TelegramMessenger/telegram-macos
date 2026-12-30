import Foundation
import SettingsUI
import StarsUI
import TelegramCore

extension GiftCardsLoom: @retroactive SelectColorGiftCards {}

extension AppHooks {
    static func installSelectColors() {
        SelectColorHooks.makeGiftCards = { GiftCardsLoom(context: $0, fallback: $1) }
        SelectColorHooks.makeBuyGiftHeader = { gift, peer, context, onlyTon, buyForSelected in
            TransferUniqueGiftHeader.region(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: onlyTon), buyForSelected: buyForSelected)
        }
    }
}
