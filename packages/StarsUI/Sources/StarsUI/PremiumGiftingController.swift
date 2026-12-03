import TGUIKit
import Postbox
import TelegramContext
import InputDataUI

public func PremiumGiftingController(context: any AccountContextProtocol, peerIds: [PeerId]) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = PremiumGiftingLoomLibrary.make(context: context, peerIds: peerIds)
    return LoomScreens.make(.bundled(id: "premium.gifting", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, media: capabilities.media, images: capabilities.images, buttonTheme: PremiumGiftingLoomLibrary.buttonTheme, aboveNativesInScrolls: true) as? ModalViewController
}
