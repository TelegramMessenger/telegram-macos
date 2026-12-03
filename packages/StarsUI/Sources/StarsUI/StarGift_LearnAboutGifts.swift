import InputDataUI
import TelegramContext
import TGUIKit

public func StarGift_LearnAboutGifts(context: any AccountContextProtocol) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "stars.giftsabout", bundle: .module), environment: environment, account: context, state: StarGiftLearnAboutLoomLibrary.state, media: StarGiftLearnAboutLoomLibrary.media(context: context), images: StarGiftLearnAboutLoomLibrary.images(context: context), aboveNativesInScrolls: true) as? ModalViewController
}
