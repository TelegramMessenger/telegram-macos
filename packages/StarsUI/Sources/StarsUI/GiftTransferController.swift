import AppAnalytics
import InputDataUI
import TGUIKit
import TelegramContext
import TelegramCore

func giftTransferController(context: any AccountContextProtocol, window: Window, analyticsContext: AnalyticsContext, gift: StarGift.UniqueGift, reference: StarGiftReference, giftsContext: ProfileGiftsContext, canExportDate: Int32?, transferStars: Int64?, transfer: @escaping (EnginePeer, @escaping () -> Void) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = GiftTransferLoomLibrary.make(context: context, window: window, analyticsContext: analyticsContext, gift: gift, reference: reference, giftsContext: giftsContext, canExportDate: canExportDate, transferStars: transferStars, transfer: transfer)
    return LoomScreens.make(.bundled(id: "stars.gift.transfer", bundle: .module), environment: environment, account: context,
                            libraries: config.libraries,
                            images: config.images,
                            modal: GiftTransferLoomLibrary.modal(analyticsContext: analyticsContext)) as? ModalViewController
}
