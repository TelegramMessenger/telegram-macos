import Foundation
import InputDataUI
import PlatformServices
import TelegramContext
import TelegramCore

struct WebpageModalPage {
    let controller: LoomScreenController
    let page: BrowserPage
}

func WebpageBrowserPage(context: any AccountContextProtocol, url: String, title: String, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager, settings: BotAppSettings? = nil, store: @escaping () -> PlatformWebStore, backend: WebpageBackend? = nil) -> WebpageModalPage? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    guard let session = WebpageSurface.make(context: context, url: url, title: title, requestData: requestData, thumbFile: thumbFile, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings, store: store, backend: backend) else { return nil }
    guard let controller = LoomScreens.make(.bundled(id: "webapp.webpage", bundle: .module), environment: environment, account: context, title: title, state: ["session": .string(session.key)], media: session.media, images: session.images) as? LoomScreenController else { return nil }
    session.attach(controller)
    return WebpageModalPage(controller: controller, page: session.page)
}
