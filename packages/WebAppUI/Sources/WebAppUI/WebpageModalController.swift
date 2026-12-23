import Foundation
import InputDataUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore
import LoomUI

struct WebpageModalPage {
    let controller: LoomScreenHost
    let page: BrowserPage
}

func WebpageBrowserPage(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize? = nil, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, botPeer: Peer? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager? = nil, settings: BotAppSettings? = nil, store: @escaping () -> PlatformWebStore) -> WebpageModalPage? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    guard let session = WebpageSurface.make(context: context, url: url, title: title, effectiveSize: effectiveSize, requestData: requestData, thumbFile: thumbFile, botPeer: botPeer, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings, store: store) else { return nil }
    guard let controller = LoomScreens.make(.bundled(id: "webapp.webpage", bundle: .module), environment: environment, account: context, title: title, state: ["session": .string(session.key)], media: session.media, images: session.images, hostTextRegistry: session.hostTextRegistry, meta: session.meta) as? LoomScreenHost else { return nil }
    session.attach(controller)
    return WebpageModalPage(controller: controller, page: session.page)
}
