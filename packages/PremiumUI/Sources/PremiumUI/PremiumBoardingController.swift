import AppAnalytics
import Cocoa
import InputDataUI
import LoomUI
import TelegramContext
import TelegramTheme
import TGUIKit

public func PremiumBoardingController(context: any AccountContextProtocol, source: PremiumLogEventsSource = .settings, openFeatures: Bool = false, presentation: TelegramPresentationTheme = theme, focusOnItemTag: PremiumBoardingEntryTag? = nil, analyticsContext: AnalyticsContext? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = PremiumBoardingLoomLibrary.make(context: context, environment: environment, source: source, openFeatures: openFeatures, presentation: presentation, focus: focusOnItemTag, analyticsContext: analyticsContext)
    //TODOLOOM(E-159) pass presentation: to LoomScreens.make for a non-default theme (stories open this page with darkAppearance)
    return LoomScreens.make(.bundled(id: "premium.boarding", bundle: .module), environment: screen.environment, account: context, title: screen.title, state: screen.state, libraries: screen.libraries, media: screen.media, layers: screen.layers, images: screen.images, modal: screen.modal, meta: screen.meta)
}
