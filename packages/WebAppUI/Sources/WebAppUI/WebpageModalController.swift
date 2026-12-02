import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public struct WebpageModalPage {
    public let controller: ViewController
    public let page: BrowserPage
}

public func WebpageBrowserPage(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize? = nil, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, botPeer: Peer? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager? = nil, settings: BotAppSettings? = nil) -> WebpageModalPage? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = WebpageModalLoomLibrary.make(context: context, url: url, title: title, effectiveSize: effectiveSize, requestData: requestData, thumbFile: thumbFile, botPeer: botPeer, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings)
    guard let controller = LoomScreens.make(.bundled(id: "webapp.webpage", bundle: .module), environment: environment, account: context, title: title, libraries: session.libraries, media: session.media, images: session.images, hostTextRegistry: session.hostTextRegistry, meta: session.meta) else { return nil }
    session.attach(controller)
    return WebpageModalPage(controller: controller, page: session.page)
}

public func WebpageModalController(context: any AccountContextProtocol, url: String, title: String, effectiveSize: NSSize? = nil, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, botPeer: Peer? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager? = nil, settings: BotAppSettings? = nil) -> ViewController? {
    WebpageBrowserPage(context: context, url: url, title: title, effectiveSize: effectiveSize, requestData: requestData, thumbFile: thumbFile, botPeer: botPeer, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings)?.controller
}
