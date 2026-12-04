import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI

public func GiveawayModalController(context: any AccountContextProtocol, peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = GiveawayLoomLibrary.make(context: context, peerId: peerId, prepaid: prepaid, isGroup: isGroup)
    return LoomScreens.make(boostGiveawayLoomScreen(), environment: environment, account: context, libraries: capabilities.libraries, media: GiveawayLoomLibrary.media, images: capabilities.images) as? ModalViewController
}

public func boostGiveawayLoomScreen() -> LoomScreenSource {
    .bundled(id: "boost.giveaway", bundle: .module)
}
