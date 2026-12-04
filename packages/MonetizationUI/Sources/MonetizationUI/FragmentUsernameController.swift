import InputDataUI
import LoomCore
import TelegramContext
import TGUIKit

public func FragmentUsernameController(context: any AccountContextProtocol, data: FragmentItemInfoScreenInitialData) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    return LoomScreens.make(
        .bundled(id: "fragment.collectible", bundle: .module),
        environment: environment,
        account: context,
        libraries: FragmentCollectibleLoomLibrary.make(context: context, data: data),
        buttonTheme: FragmentCollectibleLoomLibrary.buttonTheme
    ) as? ModalViewController
}
