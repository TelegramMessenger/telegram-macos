import InputDataUI
import LoomCore
import TGUIKit
import TelegramContext
import TelegramCore

public func Star_AuctionAcquiredController(context: (any AccountContextProtocol), gift: StarGift.Gift, gifts: [GiftAuctionAcquiredGift]) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = Star_AuctionAcquiredLoomLibrary.make(context: context, gift: gift, gifts: gifts)
    return LoomScreens.make(.bundled(id: "stars.auction.acquired", bundle: .module), environment: environment, account: context,
                            state: config.state, libraries: config.libraries, images: config.images) as? ModalViewController
}
