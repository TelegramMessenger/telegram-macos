import InputDataUI
import LoomAppKit
import Postbox
import TelegramContext

public func PremiumGiftingController(context: any AccountContextProtocol, peerIds: [PeerId]) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(15) })
    let order = PremiumGiftOrder(context: context, recipients: peerIds)
    guard let modal = LoomScreens.make(.bundled(id: "premium.gifting", bundle: .module), environment: environment, account: context, media: order.media, images: avatars, aboveNativesInScrolls: true) as? LoomScreenModal else { return nil }
    _ = modal.screen.hostObject("premiumGift") { order }
    order.onBack = { [weak screen = modal.screen] in _ = screen?.handle("perkClosed") }
    modal.screen.onPublish = { _ in order.retire() }
    return modal
}
