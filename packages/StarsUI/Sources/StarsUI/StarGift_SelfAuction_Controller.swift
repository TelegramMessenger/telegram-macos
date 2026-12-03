import InputDataUI
import TGUIKit
import TelegramContext
import TelegramCore

public func StarGift_SelfAuction_Controller(context: any AccountContextProtocol, gift: StarGift, attributes: [StarGift.UniqueGift.Attribute], giftAuctionContext: GiftAuctionContext) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = StarGift_SelfAuction_LoomLibrary.make(context: context, gift: gift, attributes: attributes, giftAuctionContext: giftAuctionContext)
    return LoomScreens.make(.bundled(id: "stars.selfauction", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, layers: capabilities.layers, images: capabilities.images) as? ModalViewController
}
