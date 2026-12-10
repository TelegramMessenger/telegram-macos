import AppAnalytics
import Foundation
import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public enum StarsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("stars.app_examples", bundle: .module)
        LoomScreenRegistry.register("stars.gift_offer", bundle: .module) { context, arguments in
            guard let peer = arguments.native("peer", as: EnginePeer.self),
                  let gift = arguments.native("gift", as: StarGift.UniqueGift.self) else {
                return nil
            }
            let resultToken = arguments.native("resultToken", as: String.self) ?? UUID().uuidString
            return StarGiftOfferLoomLibrary.make(context: context, peer: peer, gift: gift, resultToken: resultToken)
        }
        LoomScreenRegistry.register("stars.fragment_price", bundle: .module) { context, arguments in
            let token = arguments.native("token", as: String.self) ?? UUID().uuidString
            let initialAmount = arguments.native("initialAmount", as: Int64.self)
            let limits = FragmentGiftPriceLoomLibrary.limits(context)
            return FragmentGiftPriceLoomLibrary.make(minimum: limits.minimum, maximum: limits.maximum, initialAmount: initialAmount, token: token)
        }
        LoomScreenRegistry.register("stars.onchain_offer", bundle: .module) { context, arguments in
            guard let gift = arguments.native("gift", as: StarGift.UniqueGift.self),
                  let submit = arguments.native("submit", as: ((Int64, Int32, StarGiftOnchainOfferFundingForm?) -> Void).self) else {
                return nil
            }
            let window = arguments.native("window", as: Window.self) ?? context.window
            let initialAmount = arguments.native("initialAmount", as: String.self) ?? arguments.state["amountText"]?.asString ?? ""
            let initialDuration = arguments.native("initialDuration", as: Int32.self)
                ?? arguments.state["duration"]?.asInt.flatMap(Int32.init(exactly:))
                ?? 172800
            return StarGiftOnchainOfferLoomLibrary.make(
                context: context,
                window: window,
                gift: gift,
                initialAmount: initialAmount,
                initialDuration: initialDuration,
                submit: submit
            )
        }
        LoomScreenRegistry.register("stars.auction.list", bundle: .module) { context, arguments in
            guard let activeState = arguments.native("activeState", as: [GiftAuctionContext.State].self) else {
                return nil
            }
            return StarAuctionListLoomLibrary.make(context: context, items: StarAuctionListLoomLibrary.items(activeState))
        }
        LoomScreenRegistry.register("stars.nft_value", bundle: .module) { context, arguments in
            guard let gift = arguments.native("gift", as: StarGift.Gift.self),
                  let uniqueGift = arguments.native("uniqueGift", as: StarGift.UniqueGift.self),
                  let valueInfo = arguments.native("valueInfo", as: StarGift.UniqueGift.ValueInfo.self) else {
                return nil
            }
            return StarGiftNftValueLoomLibrary.make(context: context, gift: gift, uniqueGift: uniqueGift, valueInfo: .init(valueInfo))
        }
        AppActions.register(.featureMakeStarReactionsModal) { context, message in
            Star_ReactionsController(context: context, source: .message(.init(message)))
        }
        AppActions.register(.featureMakeGiftingModal) { context, input in
            GiftingController(context: context, peerId: input.0, isBirthday: input.1)
        }
        AppActions.register(.featureMakeStarPurchasePaidMediaModal) { context, input in
            Star_PurschaseInApp(
                context: context,
                invoice: input.0,
                source: .message(input.1),
                type: .paidMedia(input.2, .init(photoCount: input.3, videoCount: input.4)),
                analyticsContext: input.5
            )
        }
        AppActions.register(.featureMakeStarPurchaseMessageModal) { context, input in
            Star_PurschaseInApp(
                context: context,
                invoice: input.0,
                source: .message(input.1),
                analyticsContext: input.2
            )
        }
        AppActions.register(.featureMakeStarTransactionModal) { context, input in
            Star_TransactionScreen(
                context: context,
                fromPeerId: input.0,
                peer: input.1,
                transaction: input.2
            )
        }
        AppActions.register(.featureMakeStarAuctionBidModal) { context, input in
            Star_AuctionBidController(context: context, peerId: input.0, gift: input.1, auctionContext: input.2, hideName: true, text: "", entities: [])
        }
        AppActions.register(.featureShowMultigift) { context, input in
            multigift(context: context, selected: input.0, morphSource: input.1)
        }
        AppActions.register(.featureShowStarsProlongSubscriptionTopup) { context, input in
            showStarsTopup(context: context, source: .prolongSubscription(input.1, input.2), for: input.0)
        }
    }
}
