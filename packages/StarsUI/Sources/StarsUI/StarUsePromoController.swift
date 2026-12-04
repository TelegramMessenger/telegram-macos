import TGUIKit
import TelegramContext
import InputDataUI

public func StarUsePromoController(context: any AccountContextProtocol) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "stars.promo", bundle: .module), environment: environment, account: context, media: StarsLoomLibrary.promoMedia) as? ModalViewController
}
