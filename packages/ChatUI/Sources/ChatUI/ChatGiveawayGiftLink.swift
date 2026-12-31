import ChatCore
import Foundation
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils

enum ChatGiveawayGiftLink {
    static func open(message: EngineMessage, action: TelegramMediaAction, slug: String?, fromGiveaway: Bool, days: Int32, unclaimed: Bool, context: any AccountContextProtocol) {
        guard let fromId = message.author?.id else {
            return
        }
        let toId = message.id.peerId
        
        if fromGiveaway {
            if let slug = slug {
                inAppLink.route(.gift(link: "", slug: slug), context).open()
            } else {
                switch action.action {
                case let .prizeStars(amount, _, boostPeerId, transactionId, giveawayMessageId):
                    if let transactionId, let boostPeerId, let peer = message.peers[boostPeerId].map(EnginePeer.init) {
                        
                        let transaction = StarsContext.State.Transaction(flags: [.isGift], id: transactionId, count: .init(amount: .init(value: amount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(peer), title: nil, description: nil, photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: giveawayMessageId, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil, storyId: nil)
                        
                        showGiftTransaction(transaction, from: peer, context: context)
                    }
                default:
                    break
                }
                
            }
        } else {
            context.showPremium(.gift(from: fromId, to: toId, months: days, slug: slug, unclaimed: unclaimed))
        }
    }
}
