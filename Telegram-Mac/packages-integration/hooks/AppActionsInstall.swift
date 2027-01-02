import AppWiring
import ChatModeTypes
import ChatUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import InputDataUI
import PeerInfoUI
import PlatformServices
import SettingsUI
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import WalletContext
import WalletUI

func registerForAccount<Input, Output>(_ action: AppAction<Input, Output>, whenUnavailable: @autoclosure @escaping () -> Output,
                                       _ handler: @escaping (AccountContext, Input) -> Output) {
    AppActions.register(action) { context, input in
        guard let context = context as? AccountContext else { return whenUnavailable() }
        return handler(context, input)
    }
}

func registerForAccount<Input>(_ action: AppAction<Input, Void>, _ handler: @escaping (AccountContext, Input) -> Void) {
    registerForAccount(action, whenUnavailable: (), handler)
}

@available(macOS 10.15, *)
private func registerWalletAction<Input>(_ action: AppAction<Input, Void>, _ handler: @escaping (AccountContext, WalletContext, Input) -> Void) {
    registerForAccount(action) { context, input in
        guard let wallet = context.walletContext else { return }
        handler(context, wallet, input)
    }
}

func installLoomScreens() {
    ChatLoomScreens.register()
    WalletLoomScreens.register()
}

private var crashReportSource: String {
    #if APP_STORE
    return "appstore"
    #elseif STABLE
    return "stable"
    #elseif BETA
    return "beta"
    #elseif ALPHA
    return "alpha"
    #elseif GITHUB
    return "github"
    #else
    return "debug"
    #endif
}

func installAppActions() {
    AppHooks.install(account: { appDelegate?.currentApplicationContext?.context })
    FeatureNavigationHooks.isEmptyChatController = isEmptyChatPane
    installWalletAppActions()
    installSettingsAppActions()
    installStarsAppActions()
    AppHooks.installCrashReportCard(channel: crashReportSource, others: [.dictator])
}

private func installStarsAppActions() {
    StarsHooks.onchainGiftTransferAddress = normalizedWalletAddress
    #if APP_STORE
    StarGift.UniqueGift.resaleOnlyForStars = true
    #endif
    registerForAccount(.starsGiftTransferBlockchainOption, whenUnavailable: nil) { context, input in
        giftTransferBlockchainOption(context: context, window: input.0, gift: input.1, reference: input.2, profileGiftsContext: input.3, analyticsContext: input.4, request: input.5, walletAddress: {
            if #available(macOS 10.15, *) { return context.walletContext?.stateValue.phase.walletInfo?.address }
            return nil
        }, openWallet: {
            if #available(macOS 10.15, *) { WalletUI.showWallet(context: context, walletContext: context.walletContext, for: input.0, analyticsContext: input.4, opensCollectibles: true) }
        })
    }
    if #available(macOS 10.15, *) {
        registerForAccount(.starsCanManageOnchainGift, whenUnavailable: false) { WalletUI.canManageOnchainGift(peerId: $0.peerId, gift: $1, walletAddress: $0.walletContext?.stateValue.phase.walletInfo?.address) }
        registerForAccount(.starsCanMakeOnchainGiftOffer, whenUnavailable: false) { WalletUI.canMakeStarGiftOnchainOffer(context: $0, gift: $1) }
        registerForAccount(.starsOpenMarketplaceWallet) { context, window in
            if context.walletContext != nil {
                WalletUI.showWallet(context: context, walletContext: context.walletContext, for: window)
            } else {
                context.showStars(currency: .ton, in: window)
            }
        }
        registerForAccount(.starsDepositForOnchainGiftOffer) { WalletUI.depositForOnchainGiftOffer(context: $0, window: $1.0, required: $1.1) }
        AppActions.register(.starsSendOnchainGiftOffer) { context, input in
            guard let context = context as? AccountContext else { input.4?.finishPreparation(); return }
            WalletUI.sendStarGiftOnchainOffer(context: context, window: input.0, gift: input.1, amount: input.2, duration: input.3, fundingForm: input.4)
        }
        registerForAccount(.starsResolveOnchainGiftOffer) { WalletUI.resolveStarGiftOnchainOffer(context: $0, messageId: $1.0, decision: $1.1) }
        registerForAccount(.starsBuyCraftGift) { WalletUI.buyCraftGift(context: $0, window: $1.0, gift: $1.1, ready: $1.2) }
        registerForAccount(.starsPerformOnchainGiftAction) { WalletUI.performOnchainGiftWalletAction(context: $0, window: $1.0, gift: $1.1, action: $1.2, submitted: $1.3, failed: $1.4) }
        registerForAccount(.starsGiftMoveToGiftsAction, whenUnavailable: nil) { context, input in
            guard case let .address(address) = input.1.owner, let walletContext = context.walletContext, WalletContext.isSelfTransfer(recipient: address, walletAddress: walletContext.stateValue.phase.walletInfo?.address) else { return nil }
            let gift = input.1
            return { WalletUI.walletMoveCollectibleToGifts(context: context, walletContext: walletContext, collectible: nil, slug: gift.slug, name: "\(gift.title) #\(gift.number)", window: input.0) }
        }
    }
}

private func installSettingsAppActions() {
    AppActions.register(.settingsWithWalletAvailability) { context, completion in
        if #available(macOS 10.15, *) { (context as! AccountContext).withWalletAvailability(completion) } else { completion(false) }
    }
    AppActions.register(.featureHasWallet) { context, _ in
        if #available(macOS 10.15, *) { return (context as? AccountContext)?.walletContext != nil }
        return false
    }
    registerForAccount(.settingsShowWallet) { context, input in
        if #available(macOS 10.15, *) { WalletUI.showWallet(context: context, walletContext: context.walletContext, for: input.0, morphRegion: input.1.map { source in { source()?.appKitView.map { .init(view: $0, rect: $0.bounds) } } }) }
    }
    AppActions.register(.settingsWalletBalance) { context, _ in
        guard #available(macOS 10.15, *) else { return .single(nil) }
        return (context as? AccountContext)?.walletContext?.settingsBalance ?? .single(nil)
    }
}

private func installWalletAppActions() {
    AppActions.register(.walletOpenGiftCraft, openWalletGiftCraft)
    if #available(macOS 10.15, *) {
        WalletUIHooks.install(.init(
            walletContext: { ($0 as? AccountContext)?.walletContext },
            giftReviewHeader: { TransferUniqueGiftHeader.region(gift: $0, context: $1, transferType: .onchainConfirmation(""), close: $2) },
            onrampNavigation: { context, url in (context as? AccountContext).flatMap { AppLinks.walletOnrampNavigation($0, url) } },
            syncPasscodeCredential: syncPasscodeCredential(code:rootPath:),
            authenticateBiometrics: authenticateWalletBiometricsPrompt(namespace:lifetime:reason:completion:)
        ), withWalletAvailability: { $0.concrete.withWalletAvailability($1) })
        registerWalletAction(.peerInfoSendMoney) { showWalletSendMoney(context: $0, walletContext: $1, peer: EnginePeer($2.0), analyticsContext: $2.1) }
        registerForAccount(.peerInfoPreloadPeerCard) { preloadWalletPeerCard(context: $0, card: $1) }
        registerWalletAction(.peerInfoShowPeerBalance) { showWalletPeerBalance(context: $0, walletContext: $1, peer: EnginePeer($2.0), morphSource: $2.1, analyticsContext: $2.2) }
    } else {
        AppActions.register(.peerInfoSendMoney) { _, _ in }
        AppActions.register(.peerInfoPreloadPeerCard) { _, _ in }
        AppActions.register(.peerInfoShowPeerBalance) { _, _ in }
    }
}
