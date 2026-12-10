import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import AppAnalytics
import InputDataUI
import WalletContext
import LoomCore

@available(macOS 10.15, *)
func makeWalletSendPresentation(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialAddress: String?, initialRecipientPublicKey: Data? = nil, peer: Peer?, initialAmount: Int64? = nil, initialComment: String? = nil, transferAnimation: WalletSendTransferAnimation? = nil, transferAnimationWillStart: ((String) -> Void)? = nil, completed: (() -> Void)? = nil, parent: LoomModalController? = nil, staking: WalletStakingSession? = nil, unstake: Bool = false) -> ViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let send = WalletSendLoomLibrary.make(context: context, environment: environment, walletContext: walletContext, initialAddress: initialAddress, initialRecipientPublicKey: initialRecipientPublicKey, peer: peer, initialAmount: initialAmount, initialComment: initialComment, transferAnimation: transferAnimation, transferAnimationWillStart: transferAnimationWillStart, completed: completed, staking: staking)
    var state = send.state
    state["drawsFooter"] = .bool(parent == nil)
    if staking != nil {
        state["stakingMode"] = .string(unstake ? "unstake" : "stake")
    }
    var meta: [String: Value] = parent == nil ? [:] : ["presentation": .string("page")]
    if staking != nil {
        meta["analytics"] = .string(unstake ? "wallet.unstake" : "wallet.stake")
    }
    let controller = LoomScreens.make(.bundled(id: "wallet.send", bundle: .module), environment: walletSendLoomEnvironment(base), account: context,
                                      state: state,
                                      libraries: send.libraries,
                                      media: send.media,
                                      images: send.images,
                                      modal: { screen, interactions, size in
                                          let modal = WalletTransferLoomModalController(screen, modalInteractions: interactions, size: size)
                                          send.bind(screen, modal)
                                          return modal
                                      },
                                      buttonTheme: { walletModalTheme },
                                      meta: meta)
    if let parent, let page = controller as? LoomScreenController {
        send.bind(page, parent)
        page.analyticsContext = parent.screen.analyticsContext ?? parent.analyticsContext
        page.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak page] in
            page?.handle("back")
        }, isCloseButton: false)
    }
    return controller
}

@available(macOS 10.15, *)
public func WalletSendController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialAddress: String? = nil, initialAmount: Int64? = nil, transferAnimation: WalletSendTransferAnimation? = nil) -> ModalViewController? {
    if let initialAddress, WalletContext.transferAddress(from: walletParseRecipient(initialAddress).address) != nil {
        return makeWalletSendPresentation(context: context, environment: environment, walletContext: walletContext, initialAddress: initialAddress, peer: nil, initialAmount: initialAmount, transferAnimation: transferAnimation) as? ModalViewController
    }
    return makeWalletRecipientController(context: context, environment: environment, walletContext: walletContext, initialQuery: initialAddress, initialAmount: initialAmount, transferAnimation: transferAnimation)
}

@available(macOS 10.15, *)
public func WalletSendController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, initialAmount: Int64? = nil, transferAnimation: WalletSendTransferAnimation? = nil, transferAnimationWillStart: ((String) -> Void)? = nil, completed: (() -> Void)? = nil) -> ModalViewController? {
    return makeWalletSendPresentation(context: context, environment: environment, walletContext: walletContext, initialAddress: nil, peer: peer, initialAmount: initialAmount, transferAnimation: transferAnimation, transferAnimationWillStart: transferAnimationWillStart, completed: completed) as? ModalViewController
}

@available(macOS 10.15, *)
public func WalletSendController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, address: String, publicKey: Data? = nil, initialAmount: Int64? = nil, transferAnimation: WalletSendTransferAnimation? = nil, completed: (() -> Void)? = nil) -> ModalViewController? {
    return makeWalletSendPresentation(context: context, environment: environment, walletContext: walletContext, initialAddress: address, initialRecipientPublicKey: publicKey, peer: peer, initialAmount: initialAmount, transferAnimation: transferAnimation, completed: completed) as? ModalViewController
}

@available(macOS 10.15, *)
func makeWalletCommentInputModal(context: any AccountContextProtocol, comment: String?, isPublic: Bool, completion: @escaping (String?, Bool) -> Void) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let isEditing = comment?.isEmpty == false
    let loomEnvironment = walletLoomEnvironment(base)
    return LoomScreens.make(.bundled(id: "wallet.sendComment", bundle: .module), environment: loomEnvironment, account: context,
                            title: loomEnvironment.context.localize(isEditing ? "Wallet.SendController.EditComment" : "Wallet.SendController.AddComment"),
                            state: ["comment": .string(comment ?? ""), "isPublic": .bool(isPublic)],
                            libraries: WalletSendLoomLibrary.makeComment(),
                            modal: { WalletTransferLoomModalController($0, modalInteractions: $1, size: $2) },
                            buttonTheme: { walletModalTheme },
                            meta: ["button": .string(isEditing ? "Wallet.SendController.Save" : "Wallet.SendController.Add")],
                            onResult: { result in
                                guard case let .record(record) = result else { return }
                                let text = record["comment"]?.asString ?? ""
                                let isPublic = record["isPublic"]?.isTruthy == true
                                completion(text.isEmpty ? nil : text, isPublic)
                            }) as? ModalViewController
}
