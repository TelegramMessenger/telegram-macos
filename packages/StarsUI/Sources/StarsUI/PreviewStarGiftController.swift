import Foundation
import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI

public enum PreviewGiftSource : Equatable {
    case starGift(option: PeerStarGift)
    case premium(option: PremiumGiftProduct, starOption: PremiumGiftProduct?)
}

public func PreviewStarGiftController(context: (any AccountContextProtocol), option: PreviewGiftSource, peer: EnginePeer, disallowedGifts: TelegramDisallowedGifts, starGiftsProfile: ProfileGiftsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = PreviewStarGiftLoomLibrary.make(context: context, option: option, peer: peer, disallowedGifts: disallowedGifts, starGiftsProfile: starGiftsProfile)
    let source = LoomScreenSource.bundled(id: "stars.gift.preview", bundle: Bundle.module)
    return LoomScreens.make(source, environment: environment, account: context, state: config.initialState, libraries: config.libraries, layers: config.layers, images: config.images, hostTextRegistry: config.hostTextRegistry) as? ModalViewController
}
