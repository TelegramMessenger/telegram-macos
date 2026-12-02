import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public func WalletReplaceController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "wallet.replace", bundle: .module), environment: walletLoomEnvironment(base), account: context,
                            libraries: walletReplaceLoomLibrary(context: context, environment: environment, walletContext: walletContext),
                            modal: { WalletLoomModalController($0, modalInteractions: $1, size: $2) },
                            buttonTheme: { walletModalTheme }) as? LoomModalController
}
