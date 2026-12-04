import TelegramContext
import TGUIKit
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public func WalletConnectedAppsController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> ModalViewController? {
    guard let loomEnvironment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    return walletConnectedAppsLoomModal(context: context, environment: environment, walletContext: walletContext, loomEnvironment: loomEnvironment)
}
