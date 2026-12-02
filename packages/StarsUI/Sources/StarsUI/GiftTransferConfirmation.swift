import AppAnalytics
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore

public func giftTransferConfirmController(context: any AccountContextProtocol, analyticsContext: AnalyticsContext?, gift: StarGift.UniqueGift, peer: EnginePeer, transferStars: Int64?, transfer: @escaping () -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = GiftTransferConfirmLoomLibrary.make(context: context, gift: gift, peer: peer, transfer: transfer)
    let screen = LoomScreens.make(.bundled(id: "stars.gift.transfer.confirm", bundle: .module), environment: environment, account: context,
                                  state: ["gift": GiftTransferConfirmLoomLibrary.record(gift: gift, peer: peer, transferStars: transferStars, header: GiftTransferConfirmLoomLibrary.header(context: context, gift: gift, peer: peer, images: config.images))],
                                  libraries: config.libraries, layers: config.layers, images: config.images) as? LoomScreenController
    screen?.analyticsContext = analyticsContext
    return screen
}
