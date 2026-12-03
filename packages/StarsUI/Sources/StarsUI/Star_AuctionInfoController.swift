import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI

public func Star_AuctionInfoController(context: any AccountContextProtocol, gift: StarGift.Gift, ok: @escaping () -> Void = {}) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = StarAuctionInfoLoomLibrary.make(context: context, gift: gift)
    return LoomScreens.make(.bundled(id: "stars.auction.info", bundle: .module), environment: environment, account: context,
                            libraries: capabilities.libraries, layers: capabilities.layers, onResult: { _ in ok() }) as? ModalViewController
}
