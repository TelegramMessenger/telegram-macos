import Cocoa
import InAppSettings
import InputDataUI
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public func PremiumBoardingFeaturesController(_ context: any AccountContextProtocol, presentation: TelegramPresentationTheme, value: PremiumValue, stickers: [TelegramMediaFile], configuration: PremiumPromoConfiguration, frame: NSRect, back: @escaping () -> Void, makeAcceptView: () -> PremiumFeaturesAccept?) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = PremiumBoardingFeaturesLoomLibrary.make(context: context, presentation: presentation, value: value, stickers: stickers, configuration: configuration, size: frame.size, back: back, accept: makeAcceptView())
    let controller = LoomScreens.make(.bundled(id: "premium.features", bundle: .module), environment: environment, account: context, state: screen.state, libraries: screen.libraries, media: screen.media, layers: screen.layers, images: screen.images)
    controller?._frameRect = frame
    (controller as? LoomScreenController)?.isEmbeddedPage = true
    return controller
}
