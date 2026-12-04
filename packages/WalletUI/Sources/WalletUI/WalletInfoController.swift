import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore

public enum WalletInfoMode {
    case wallet
    case gram
    case firstGrams
    case recovery
}

@available(macOS 10.15, *)
public func WalletInfoController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, mode: WalletInfoMode, completion: (() -> Void)? = nil) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: mode == .recovery ? "wallet.recoveryWarning" : "wallet.info", bundle: .module), environment: walletInfoLoomEnvironment(base), account: context,
                            state: ["mode": .string("\(mode)")],
                            libraries: walletInfoLoomLibrary(context: context, environment: environment, walletContext: walletContext),
                            media: walletInfoMedia,
                            modal: { WalletLoomModalController($0, modalInteractions: $1, size: $2) },
                            buttonTheme: { walletModalTheme },
                            onResult: { _ in completion?() }) as? ModalViewController
}
