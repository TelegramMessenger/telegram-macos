import TelegramContext
import InputDataUI
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import WalletContext
import LoomCore

@available(macOS 10.15, *)
public func WalletController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, opensCollectibles: Bool = false, opensStaking: Bool = false) -> LoomModalController? {
    makeWalletController(context: context, environment: environment, walletContext: walletContext, opensCollectibles: opensCollectibles, opensStaking: opensStaking,
                         stakingSource: WalletStakingSource.make(wallet: walletContext, context: context, environment: environment))
}

@available(macOS 10.15, *)
func makeWalletController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, opensCollectibles: Bool, opensStaking: Bool, stakingSource: WalletStakingSource) -> LoomModalController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let home = WalletHomeLoomSession.make(context: context, environment: environment, walletContext: walletContext, opensCollectibles: opensCollectibles, stakingSource: stakingSource)
    let session = home.session
    let modal = LoomScreens.make(.bundled(id: "wallet.home", bundle: .module), environment: walletLoomEnvironment(base), account: context,
                                 state: ["opensStaking": .bool(opensStaking)], libraries: home.libraries, media: session.media.media, mediaMeasure: session.media.measure, images: session.avatars,
                                 modal: { screen, interactions, size in
                                     let modal = WalletHomeLoomModalController(screen, modalInteractions: interactions, size: size)
                                     modal.session = session
                                     session.modal = modal
                                     return modal
                                 }) as? LoomModalController
    guard let modal else {
        session.invalidate()
        return nil
    }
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
) -> (LoomModalController, () -> Void)? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let made = WalletTonConnectLoomSession.make(context: context, environment: environment, walletContext: walletContext, subject: subject, showConnectionSuccess: showConnectionSuccess, requestingBot: requestingBot, inputDelay: inputDelay, approve: approve, cancelled: cancelled, closed: closed)
    let session = made.session
    let loomEnvironment = walletLoomEnvironment(base)
    let modal = LoomScreens.make(.bundled(id: "wallet.tonconnect", bundle: .module), environment: loomEnvironment, account: context,
                                 libraries: made.libraries, media: session.media, mediaMeasure: session.measure, images: session.images,
                                 modal: { screen, interactions, size in
                                     let modal = WalletTonConnectLoomModalController(screen, modalInteractions: interactions, size: size)
                                     modal.session = session
                                     session.attach(to: modal)
                                     return modal
                                 }, buttonTheme: { walletModalTheme },
                                 meta: ["analytics": .string(session.analytics), "modalBackground": .string(session.isSigning ? "background" : "card")]) as? LoomModalController
    guard let modal else { return nil }
    return (modal, { [weak session] in session?.dismiss() })
}
