import Cocoa
import TGUIKit
import TelegramContext
import TelegramCore
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public enum WalletTransactionSubject {
    case transaction(WalletContext.Transaction)
    case preview(address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?)
    case collectiblePreview(address: String, recipientPeer: EnginePeer? = nil, collectible: WalletContext.Collectible)
}

public enum WalletTransactionOrigin {
    case wallet
    case chat
}

@available(macOS 10.15, *)
public func WalletTransactionController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, subject: WalletTransactionSubject, origin: WalletTransactionOrigin = .wallet, decryptCommentOnOpen: Bool = false, transferAnimation: WalletSendTransferAnimation? = nil, onSuccess: (() -> Void)? = nil) -> ModalViewController? {
    makeWalletTransactionController(context: context, environment: environment, walletContext: walletContext, subject: subject,
                                    origin: origin, decryptCommentOnOpen: decryptCommentOnOpen, transferAnimation: transferAnimation, onSuccess: onSuccess)
}

@available(macOS 10.15, *)
func makeWalletTransactionController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, subject: WalletTransactionSubject, origin: WalletTransactionOrigin = .wallet, decryptCommentOnOpen: Bool = false, transferAnimation: WalletSendTransferAnimation? = nil, onSuccess: (() -> Void)? = nil, source: WalletStakingSource? = nil) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let built = WalletTransactionLoomLibrary.make(
        baseEnvironment: base,
        context: context,
        environment: environment,
        walletContext: walletContext,
        subject: subject,
        origin: origin,
        decryptCommentOnOpen: decryptCommentOnOpen,
        transferAnimation: transferAnimation,
        onSuccess: onSuccess,
        source: source
    )
    return LoomScreens.make(
        .bundled(id: "wallet.transaction", bundle: .module),
        environment: built.environment,
        account: context,
        libraries: built.libraries,
        media: built.media,
        layers: built.layers,
        images: built.images,
        hostTextRegistry: built.hostTextRegistry,
        modal: { WalletTransactionLoomLibrary.makeModal($0, interactions: $1, size: $2, subject: subject) },
        buttonTheme: built.buttonTheme,
        meta: built.meta,
        onClose: built.onClose
    ) as? ModalViewController
}
