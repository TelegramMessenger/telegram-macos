import ChatModeTypes
import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TGUIKit

public func FragmentAdsInfoController(context: any AccountContextProtocol, message: Message?, interactions: (any ChatInteractionProtocol)?) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "monetization.fragment_ads_info", bundle: .module),
        environment: environment,
        account: context,
        state: ["hasAdMenu": .bool(message != nil && interactions != nil)],
        libraries: MonetizationLoomLibrary.make(context: context, message: message, interactions: interactions),
        buttonTheme: MonetizationLoomLibrary.buttonTheme
    ) as? ModalViewController
}

public func SearchAdAboutController(context: any AccountContextProtocol) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "monetization.fragment_ads_info", bundle: .module),
        environment: environment,
        account: context,
        state: ["searchAd": .bool(true)],
        libraries: MonetizationLoomLibrary.make(context: context),
        buttonTheme: MonetizationLoomLibrary.buttonTheme,
        meta: ["analytics": .string("search.ad_info")]
    ) as? ModalViewController
}
