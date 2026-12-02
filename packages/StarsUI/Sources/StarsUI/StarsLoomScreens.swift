import Foundation
import InputDataUI
import LoomCore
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
            return FragmentGiftPriceLoomLibrary.make(limits: FragmentGiftPriceLoomLibrary.limits(context), token: token)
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
    }
}
