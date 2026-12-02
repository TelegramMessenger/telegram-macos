import TelegramContext
import TGUIKit
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public func WalletCollectibleDetailsController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible, collectibleSent: ((String) -> Void)? = nil) -> ModalViewController? {
    return WalletCollectibleDetailsController(context: context, environment: environment, walletContext: walletContext, collectible: collectible, cardStage: nil, collectibleSent: collectibleSent)
}

@available(macOS 10.15, *)
func WalletCollectibleDetailsController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible, cardStage: WalletCollectablesStage?, collectibleSent: ((String) -> Void)? = nil) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let details = WalletCollectibleDetailsLoomLibrary.make(context: context, environment: environment, walletContext: walletContext, collectible: collectible, cardStage: cardStage)
    return LoomScreens.make(.bundled(id: "wallet.collectible", bundle: .module), environment: walletCollectibleLoomEnvironment(base), account: context,
                            libraries: details.libraries,
                            media: details.media,
                            images: details.images,
                            hostTextRegistry: details.textRegistry,
                            modal: details.modal,
                            buttonTheme: { walletModalTheme },
                            onResult: { if let address = $0.asString { collectibleSent?(address) } },
                            onClose: details.deactivate) as? ModalViewController
}
