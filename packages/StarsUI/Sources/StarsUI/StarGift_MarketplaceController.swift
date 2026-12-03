import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI

public func StarGift_MarketplaceController(context: any AccountContextProtocol, peerId: PeerId, gift: StarGift.Gift, craftGiftsContext: CraftGiftsContext? = nil, excludedReferences: Set<StarGiftReference> = [], validateGift: ((ProfileGiftsContext.State.StarGift) -> Bool)? = nil, selectGift: ((ProfileGiftsContext.State.StarGift) -> Void)? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = StarGift_MarketplaceLoomLibrary.make(context: context, peerId: peerId, gift: gift, craftGiftsContext: craftGiftsContext, excludedReferences: excludedReferences, validateGift: validateGift, selectGift: selectGift)
    return LoomScreens.make(.bundled(id: "stars.marketplace", bundle: .module), environment: environment, account: context, state: screen.state, libraries: screen.libraries, layers: screen.layers, images: screen.images, hostTextRegistry: screen.hostTextRegistry, meta: screen.meta, onResult: screen.onResult) as? ModalViewController
}
