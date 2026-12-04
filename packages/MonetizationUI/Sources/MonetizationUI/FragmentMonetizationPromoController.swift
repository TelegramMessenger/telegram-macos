import Postbox
import TGUIKit
import LoomCore
import TelegramContext
import InputDataUI

public func FragmentMonetizationPromoController(context: any AccountContextProtocol, peerId: PeerId, isBot: Bool) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }

    return LoomScreens.make(
        .bundled(id: "monetization.promo", bundle: .module),
        environment: environment,
        account: context,
        state: ["isBot": .bool(isBot)],
        buttonTheme: MonetizationLoomLibrary.buttonTheme
    ) as? ModalViewController
}
