import Foundation
import ImageDecodeXPC
import InputDataUI
import PlatformServices
import TelegramContext
import TelegramCore

struct WebpageModalPage {
    let controller: LoomScreenController
    let page: BrowserPage
}

func WebpageBrowserPage(context: any AccountContextProtocol, url: String, title: String, requestData: WebpageModalRequestData? = nil, thumbFile: TelegramMediaFile? = nil, fromMenu: Bool? = nil, hasSettings: Bool = false, browser: BrowserLinkManager, settings: BotAppSettings? = nil, store: @escaping () -> PlatformWebStore, backend: WebpageBackend? = nil) -> WebpageModalPage? {
    guard let provider = context as? LoomUIContextProviding else { return nil }
    guard let session = WebpageModalSession(context: context, url: url, title: title, requestData: requestData, thumbFile: thumbFile, fromMenu: fromMenu, hasSettings: hasSettings, browser: browser, settings: settings, store: store, backend: backend) else { return nil }
    var images = provider.loomImages
    if let data = settings?.placeholderData {
        images = LoomChainedImageSource(.exact("webpage:placeholder"), fallback: images) { _, _, scale, _, update in
            let task = ImageDecodeClient.shared.stickerThumbnail(data, size: CGSize(width: 50, height: 50), scale: scale) { update($0, false) }
            return .init(cancel: task.cancel)
        }
    }
    guard let controller = LoomScreens.make(.bundled(id: "webapp.webpage", bundle: .module), environment: provider.loomUI, account: context, title: title, state: ["session": .string(session.sessionKey)], media: session.mediaFactory, images: images) as? LoomScreenController else { return nil }
    session.attach(controller: controller)
    return WebpageModalPage(controller: controller, page: session)
}
