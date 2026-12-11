import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI

public func StarGift_MarketplaceController(context: any AccountContextProtocol, peerId: PeerId, gift: StarGift.Gift, craftGiftsContext: CraftGiftsContext? = nil, excludedReferences: Set<StarGiftReference> = [], validateGift: ((ProfileGiftsContext.State.StarGift) -> Bool)? = nil, selectGift: ((ProfileGiftsContext.State.StarGift) -> Void)? = nil) -> ModalViewController? {
    makeMarketplaceController(context: context, peerId: peerId, gift: gift, craftGiftsContext: craftGiftsContext, excludedReferences: excludedReferences, validateGift: validateGift, selectGift: selectGift)
}

public func StarGift_GiftMarketController(context: any AccountContextProtocol) -> ModalViewController? {
    makeMarketplaceController(context: context, peerId: context.peerId, gift: nil, craftGiftsContext: nil, excludedReferences: [], validateGift: nil, selectGift: nil)
}

private func makeMarketplaceController(context: any AccountContextProtocol, peerId: PeerId, gift: StarGift.Gift?, craftGiftsContext: CraftGiftsContext?, excludedReferences: Set<StarGiftReference>, validateGift: ((ProfileGiftsContext.State.StarGift) -> Bool)?, selectGift: ((ProfileGiftsContext.State.StarGift) -> Void)?) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = StarGift_MarketplaceLoomLibrary.make(context: context, peerId: peerId, gift: gift, craftGiftsContext: craftGiftsContext, excludedReferences: excludedReferences, validateGift: validateGift, selectGift: selectGift)
    return LoomScreens.make(.bundled(id: "stars.marketplace", bundle: .module), environment: environment, account: context, state: screen.state, libraries: screen.libraries, layers: screen.layers, images: screen.images, hostTextRegistry: screen.hostTextRegistry, meta: screen.meta, onResult: screen.onResult) as? ModalViewController
}
