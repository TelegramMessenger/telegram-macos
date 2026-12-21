import TelegramContext
import InputDataUI
import Foundation
import Postbox
import WalletContext

@available(macOS 10.15, *)
func WalletController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, opensCollectibles: Bool = false, opensStaking: Bool = false) -> LoomScreenModal? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let home = WalletHomeLoomSession.make(context: context, environment: environment, walletContext: walletContext)
    let session = home.session
    let modal = LoomScreens.make(.bundled(id: "wallet.home", bundle: .module), environment: walletLoomEnvironment(base), account: context,
                                 state: ["opensStaking": .bool(opensStaking), "tab": .string(opensCollectibles ? "collectibles" : "transactions")], libraries: home.libraries, media: session.media.media,
                                 layers: session.media.layers, images: session.avatars,
                                 presentation: walletAlertPresentation) as? LoomScreenModal
    guard let modal else {
        session.invalidate()
        return nil
    }
    session.attach(to: modal)
    modal.onDeinit = {
        session.invalidate()
    }
    return modal
}

@available(macOS 10.15, *)
public func WalletTonConnectController(
    context: any AccountContextProtocol, environment: WalletUIEnvironment,
    walletContext: WalletContext,
    subject: WalletTonConnectSubject,
    showConnectionSuccess: Bool = true,
    requestingBot: Peer? = nil,
    inputDelay: TimeInterval = 0,
    approve: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void,
    cancelled: @escaping () -> Void,
    closed: @escaping () -> Void
) -> (LoomScreenModal, () -> Void)? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let session = WalletApproval(context: context, environment: environment, wallet: walletContext, subject: subject, showSuccess: showConnectionSuccess, bot: requestingBot, delay: inputDelay, authorize: approve, cancelled: cancelled, closed: closed)
    let loomEnvironment = walletLoomEnvironment(base)
    let modal = LoomScreens.make(WalletApproval.source, environment: loomEnvironment, account: context,
                                 libraries: session.controls, images: session.images,
                                 buttonTheme: { walletModalTheme }, presentation: walletAlertPresentation,
                                 meta: ["analytics": .string(session.analytics)]) as? LoomScreenModal
    guard let modal else { return nil }
    session.attach(to: modal)
    return (modal, { [weak session] in session?.dismiss() })
}
