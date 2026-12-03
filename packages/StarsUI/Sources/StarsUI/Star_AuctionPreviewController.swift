import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public func Star_AuctionPreviewController(context: any AccountContextProtocol, auctionContext: GiftAuctionContext, peerId _: EnginePeer.Id, callback: @escaping () -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = Star_AuctionPreviewLoomLibrary.make(context: context, auctionContext: auctionContext, callback: callback)
    return LoomScreens.make(.bundled(id: "stars.auctionpreview", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, layers: capabilities.layers, images: capabilities.images, onResult: capabilities.onResult) as? ModalViewController
}
