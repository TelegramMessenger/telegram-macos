import Cocoa
import InputDataUI
import LoomCore
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

func SingleTimeMediaLoomController(context: any AccountContextProtocol, message: Message, environment: LoomUIEnvironment) -> ModalViewController? {
    let screen = SingleTimeMediaLoomLibrary.make(context: context, message: message)
    return LoomScreens.make(.bundled(id: "chat.view_once", bundle: .module), environment: environment, account: context,
                            state: [
                                "voice": .bool(SingleTimeMediaLoomLibrary.isVoice(message)),
                                "incoming": .bool(message.isIncoming(context.account, true))
                            ],
                            libraries: screen.libraries, media: screen.media) as? ModalViewController
}
