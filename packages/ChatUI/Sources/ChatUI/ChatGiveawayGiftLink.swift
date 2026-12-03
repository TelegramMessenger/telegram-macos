import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import ObjcUtils
import Postbox
import SwiftSignalKit
import DateUtils
import InAppSettings
import ChatHistoryModel
import LocalAnimations
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils

enum ChatGiveawayGiftLink {
    static func open(message: Message, action: TelegramMediaAction, slug: String?, fromGiveaway: Bool, days: Int32, unclaimed: Bool, context: any AccountContextProtocol) {
        guard let fromId = message.author?.id else {
            return
        }
        let toId = message.id.peerId
        
        if fromGiveaway {
            if let slug = slug {
                ChatHistoryLink.execute(inapp: ChatHistoryLink.gift(link: "", slug: slug, context: context))
            } else {
                switch action.action {
                case let .prizeStars(amount, _, boostPeerId, transactionId, giveawayMessageId):
                    if let transactionId, let boostPeerId, let peer = message.peers[boostPeerId] {
                        
                        let transaction = StarsContext.State.Transaction(flags: [.isGift], id: transactionId, count: .init(amount: .init(value: amount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: nil, description: nil, photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: giveawayMessageId, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
                        
                        ChatNavigationHooks.shared.showGiftTransaction(context, .init(peer), transaction, .payment, nil, nil)
                    }
                default:
                    break
                }
                
            }
        } else {
            ChatNavigationHooks.shared.showPremiumGift(context, fromId, toId, days, slug, unclaimed, nil)
        }
    }
}
