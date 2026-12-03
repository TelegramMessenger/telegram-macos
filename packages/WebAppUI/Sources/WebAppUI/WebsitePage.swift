import InputDataUI
import TelegramContext

func WebsitePage(context: any AccountContextProtocol, url: String, browser: BrowserLinkManager, environment: LoomUIEnvironment? = nil) -> WebpageModalPage? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let website = WebsiteLoomLibrary.make(context: context, url: url, browser: browser)
    guard let controller = LoomScreens.make(.bundled(id: "webapp.website", bundle: .module), environment: environment, account: context, libraries: website.libraries, media: website.media, onResult: website.onResult) else { return nil }
    website.attach(controller)
    return WebpageModalPage(controller: controller, page: website.page)
}
