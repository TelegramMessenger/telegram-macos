import InputDataUI
import TelegramContext
import TGUIKit

func widgetCarouselController<Context: AccountContextProtocol>(_ context: Context, leading: [ViewController]) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let carousel = WidgetCarouselLoomLibrary.make(context: context, leading: leading + (WidgetPluginHooks.cards?(context) ?? []))
    return LoomScreens.make(.bundled(id: "widget.carousel", bundle: .module), environment: environment, account: context, state: carousel.state, libraries: carousel.libraries, media: carousel.media) as? LoomScreenController
}
