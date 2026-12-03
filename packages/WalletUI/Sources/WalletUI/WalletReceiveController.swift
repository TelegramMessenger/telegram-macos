import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public func WalletReceiveController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext?, address: String, isOwnWallet: Bool = true, appeared: (() -> Void)? = nil, closed: (() -> Void)? = nil) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let receive = WalletReceiveLoomLibrary.make(context: context, baseEnvironment: base, environment: environment, walletContext: walletContext, address: address, isOwnWallet: isOwnWallet, appeared: appeared, closed: closed)
    return LoomScreens.make(.bundled(id: "wallet.receive", bundle: .module), environment: receive.environment, account: context,
                            state: receive.state,
                            libraries: receive.libraries,
                            media: receive.media,
                            layers: receive.layers,
                            images: receive.images,
                            modal: receive.modal,
                            onClose: receive.onClose) as? ModalViewController
}
