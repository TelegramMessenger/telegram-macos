import InputDataUI
import TelegramContext
import TGUIKit

func WebappBrowserScreen(context: any AccountContextProtocol, session: WebappBrowserSession) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = WebappBrowserLoomLibrary.make(context: context, session: session)
    let screen = LoomScreens.make(
        .bundled(id: "webapp.browser", bundle: .module),
        environment: environment,
        account: context,
        libraries: capabilities.libraries,
        media: capabilities.media,
        layers: capabilities.layers,
        images: capabilities.images
    ) as? LoomScreenController
    screen?.bar = .init(height: 0)
    return screen
}
