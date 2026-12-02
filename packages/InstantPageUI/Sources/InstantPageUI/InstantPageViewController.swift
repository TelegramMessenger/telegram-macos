import Cocoa
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TGUIKit

public func InstantPageViewController(
    _ context: any AccountContextProtocol,
    url: String,
    webPage: TelegramMediaWebpage,
    message: String?,
    anchor: String? = nil,
    article: InstantPageArticle? = nil
) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let handle = article ?? InstantPageArticle(context: context, url: url, webPage: webPage, message: message, anchor: anchor)
    let built = InstantPageLoomLibrary.make(article: handle)
    let controller = LoomScreens.make(
        .bundled(id: "instantPage.article", bundle: .module),
        environment: environment,
        account: context,
        title: handle.defaultBarTitle,
        state: built.state,
        libraries: built.libraries,
        media: built.media,
        mediaMeasure: built.mediaMeasure,
        layers: built.layers,
        images: built.images
    ) as? LoomScreenController
    controller?.bar = .init(height: 0)
    handle.attach(controller)
    return controller
}
