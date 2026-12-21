import TelegramContext
import InputDataUI
import LoomCore

public enum InstantPageLoomScreens {
    public static func register() {
        InstantPageInlineView.installHooks()
        LoomScreenRegistry.registerScreen("instantPage.article", bundle: .module, requiresAccount: true) { _, arguments in
            guard let article = arguments.native("article", as: InstantPageArticle.self) else { return nil }
            return instantPageConfiguration(article)
        }
        LoomScreenRegistry.registerScreen("instantPage.instantView", bundle: .module, requiresAccount: true) { _, _ in
            nil
        }
    }
}

func instantPageConfiguration(_ handle: InstantPageArticle) -> LoomScreenConfiguration? {
    let context = handle.context
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = handle.session
    if session.binding == nil { session.binding = AppActions.perform(.articleData, context, handle) ?? nil }
    guard let binding = session.binding else { return nil }
    let libraries = LoomLibraries([])
    libraries.linkValue = { [weak session] in session?.linkUrls[$0] }
    let anchorValue = handle.initialAnchor?.removingPercentEncoding ?? handle.initialAnchor ?? ""
    return LoomScreenConfiguration(environment: environment, title: handle.defaultBarTitle,
        state: ["session": .string(binding.key), "pendingAnchor": .string(anchorValue)],
        libraries: libraries, media: session.mediaFactory, layers: session.hostedLayers, images: session.images, configure: { controller in
            guard let screen = controller as? LoomScreenController else { return }
            screen.onPublish = handle.publish
            screen.barHeight = 0
            handle.attach(screen)
        })
}
