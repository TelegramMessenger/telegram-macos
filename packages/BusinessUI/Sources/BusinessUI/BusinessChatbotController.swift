import TGUIKit
import TelegramContext
import InputDataUI

public func BusinessChatbotController(context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let setup = BusinessChatbotLoomLibrary.make(context: context)
    return LoomScreens.make(.bundled(id: "business.chatbot", bundle: .module), environment: environment, account: context, libraries: setup.libraries, images: setup.images)
}
