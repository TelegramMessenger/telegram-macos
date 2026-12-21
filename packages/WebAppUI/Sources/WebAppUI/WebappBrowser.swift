import InputDataUI
import TelegramContext

func WebappBrowserScreen(context: any AccountContextProtocol, session: WebappBrowserSession) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    guard let key = session.register() else { return nil }
    let screen = LoomScreens.make(
        .bundled(id: "webapp.browser", bundle: .module),
        environment: environment,
        account: context,
        state: ["session": .string(key)],
        media: { [weak session] element, _ in session?.makeMedia(element) },
        layers: { [weak session] in session?.hostedLayer($0) },
        images: session.images
    ) as? LoomScreenController
    screen?.onPublish = { [weak session] in session?.perform($0) }
    screen?.barHeight = 0
    return screen
}
