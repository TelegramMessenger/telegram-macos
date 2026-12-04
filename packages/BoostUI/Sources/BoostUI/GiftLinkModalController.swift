import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import LoomCore
import InputDataUI
import LoomUI

public func GiftLinkModalController(context: any AccountContextProtocol, info: PremiumGiftCodeInfo) -> ModalViewController? {
    GiftLinkModalController(context: context, info: GiftLinkInfo(info))
}

func GiftLinkModalController(context: any AccountContextProtocol, info: GiftLinkInfo) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = GiftLinkLoomLibrary.make(context: context, info: info) {
        environment.refreshTheme().theme.identity
    }
    return LoomScreens.make(.bundled(id: "boost.giftlink", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, media: capabilities.media, images: capabilities.images, hostTextRegistry: capabilities.hostText) as? ModalViewController
}
