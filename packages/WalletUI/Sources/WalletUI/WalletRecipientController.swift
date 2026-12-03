import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import WalletContext
import AppAnalytics
import LoomCore

@available(macOS 10.15, *)
func makeWalletRecipientController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialQuery: String?, initialAmount: Int64?, mode: WalletRecipientMode = .transfer, transferAnimation: WalletSendTransferAnimation? = nil, onSuccess: (() -> Void)? = nil) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let recipient = WalletRecipientLoomLibrary.make(context: context, environment: environment, walletContext: walletContext, initialQuery: initialQuery, initialAmount: initialAmount, mode: mode, transferAnimation: transferAnimation, onSuccess: onSuccess)
    return LoomScreens.make(.bundled(id: "wallet.recipient", bundle: .module), environment: walletLoomEnvironment(base), account: context,
                            state: recipient.state,
                            libraries: recipient.libraries,
                            media: WalletRecipientLoomLibrary.media,
                            images: recipient.images,
                            modal: recipient.modal,
                            buttonTheme: { walletModalTheme },
                            meta: mode == .transfer ? [:] : ["analytics": .string(AnalyticsScreen.walletCollectibleRecipient.rawValue)]) as? ModalViewController
}
