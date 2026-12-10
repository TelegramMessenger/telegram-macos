import Cocoa
import InputDataUI
import Postbox
import TGUIKit
import TelegramContext

func SingleTimeMediaLoomController(context: any AccountContextProtocol, message: Message, environment: LoomUIEnvironment) -> ModalViewController? {
    let screen = SingleTimeMediaLoomLibrary.make(context: context, message: message)
    return LoomScreens.make(.bundled(id: "chat.view_once", bundle: .module), environment: environment, account: context,
                            state: screen.state, libraries: screen.libraries, media: screen.media) as? ModalViewController
}
