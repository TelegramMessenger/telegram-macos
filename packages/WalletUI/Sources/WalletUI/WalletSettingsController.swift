import CoreGraphics
import TelegramContext
import InputDataUI
import TGUIKit
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public final class WalletSettingsLoomModalController: WalletLoomModalController {
    public override var headerContentInset: CGFloat { 56 }
}

@available(macOS 10.15, *)
public func WalletSettingsController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> ModalViewController? {
    guard let loomEnvironment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    return LoomScreens.make(.bundled(id: "wallet.settings", bundle: .module), environment: walletLoomEnvironment(loomEnvironment), account: context,
                            libraries: walletSettingsLoomLibrary(context: context, environment: environment, walletContext: walletContext),
                            modal: { WalletSettingsLoomModalController($0, modalInteractions: $1, size: $2) }) as? ModalViewController
}
