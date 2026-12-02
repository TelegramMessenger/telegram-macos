import Foundation
import InputDataUI
import Postbox
import TelegramContext
import TGUIKit

public func PollResultController(context: any AccountContextProtocol, message: Message, scrollToOption: Data? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = PollResultLoomLibrary.make(context: context, message: message, scrollToOption: scrollToOption) else { return nil }
    return LoomScreens.make(
        .bundled(id: "poll.results", bundle: .module),
        environment: environment,
        account: context,
        state: screen.state,
        libraries: screen.libraries,
        images: screen.images,
        onResult: screen.onResult
    ) as? ModalViewController
}
