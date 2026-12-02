import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import LoomCore

@available(macOS 10.15, *)
public final class WalletPasswordLoomModalController: WalletLoomModalController {
    public override var headerContentInset: CGFloat { 56 }
}

@available(macOS 10.15, *)
func WalletPasswordPrompt(context: any AccountContextProtocol, library: LoomLibraries, onClose: @escaping () -> Void) -> LoomModalController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "wallet.password", bundle: .module), environment: walletLoomEnvironment(base), account: context,
                            libraries: library,
                            modal: { WalletPasswordLoomModalController($0, modalInteractions: $1, size: $2) },
                            buttonTheme: { walletModalTheme }, onClose: onClose) as? LoomModalController
}
