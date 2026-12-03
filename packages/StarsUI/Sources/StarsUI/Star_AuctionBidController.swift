import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI

public func Star_AuctionBidController(context: any AccountContextProtocol, peerId: EnginePeer.Id, gift: StarGift.Gift, auctionContext: GiftAuctionContext, hideName: Bool = true, text: String = "", entities: [MessageTextEntity] = []) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = StarAuctionBidLoomLibrary.make(context: context, environment: environment, peerId: peerId, gift: gift, auctionContext: auctionContext, hideName: hideName, text: text, entities: entities)
    return LoomScreens.make(.bundled(id: "stars.auctionbid", bundle: .module), environment: environment, account: context, libraries: screen.libraries, layers: screen.layers, images: screen.images, hostTextRegistry: screen.hostTextRegistry) as? ModalViewController
}
