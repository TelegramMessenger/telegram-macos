import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext

public func WebGamePage(context: any AccountContextProtocol, messageId: MessageId, gameUrl: String, browser: BrowserLinkManager) -> WebpageModalPage? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let game = WebGameLoomLibrary.make(context: context, messageId: messageId, gameUrl: gameUrl, browser: browser)
    guard let controller = LoomScreens.make(.bundled(id: "webapp.game", bundle: .module), environment: environment, account: context, libraries: game.libraries, media: game.media) else { return nil }
    game.attach(controller)
    return WebpageModalPage(controller: controller, page: game.page)
}
