import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore
import TGUIKit

func walletRecipientInfoController(environment: WalletUIEnvironment, window: Window, peer: EnginePeer?, address: String, canOpenPeer: Bool, onResult: @escaping (Value) -> Void) -> ModalViewController? {
    guard let loomEnvironment = walletRecipientInfoEnvironment() else { return nil }
    let content = walletRecipientInfoContent(environment: environment, peer: peer, address: address, linksPeer: canOpenPeer)
    return LoomScreens.make(.bundled(id: "wallet.recipientInfo", bundle: .module), environment: loomEnvironment, account: nil,
                            title: content.title,
                            state: content.state,
                            libraries: walletRecipientInfoLoomLibrary(environment: environment, window: window, address: address),
                            modal: { WalletLoomModalController($0, modalInteractions: $1, size: $2) },
                            meta: walletRecipientInfoMeta(),
                            onResult: onResult) as? ModalViewController
}
