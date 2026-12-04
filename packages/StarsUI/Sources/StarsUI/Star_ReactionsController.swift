import InputDataUI
import TelegramContext
import TelegramTheme
import TGUIKit

public func Star_ReactionsController(context: any AccountContextProtocol, source: Star_ReactionsSource, presentation: TelegramPresentationTheme = theme) -> ModalViewController? {
    guard context is LoomUIContextProviding, let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let capabilities = StarReactionsLoomLibrary.make(context: context, source: source)
    return LoomScreens.make(.bundled(id: "stars.reaction", bundle: .module), environment: environment, account: context,
                            state: capabilities.state, libraries: capabilities.libraries, layers: capabilities.layers,
                            images: capabilities.images, hostTextRegistry: capabilities.hostTextRegistry,
                            meta: capabilities.meta) as? ModalViewController
}
