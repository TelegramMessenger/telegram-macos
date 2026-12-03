import Foundation
import TGUIKit
import TelegramContext
import InputDataUI

public func BusinessQuickReplyController(context: (any AccountContextProtocol)) -> ViewController {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomScreens.make(.bundled(id: "business.quickreplies", bundle: .module), environment: environment, account: context,
                                        libraries: BusinessQuickReplyLoomLibrary.make(context: context),
                                        images: BusinessQuickReplyLoomLibrary.images(context: context)) else {
        return ViewController()
    }
    return screen
}
