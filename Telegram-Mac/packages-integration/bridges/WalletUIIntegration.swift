import WidgetSandbox
import Cocoa
import Localization
import AppAnalytics
import InputDataUI
import WalletUI
import WalletContext
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import PasscodeCore

@available(macOS 10.15, *)
func showWallet(context: AccountContext, for window: Window, morphSource: (() -> NSView?)? = nil, opensCollectibles: Bool = false, opensStaking: Bool = false) {
    WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window, morphSource: morphSource, opensCollectibles: opensCollectibles, opensStaking: opensStaking)
}

@available(macOS 10.15, *)
func walletMoveGiftToProfile(context: AccountContext, walletContext: WalletContext, gift: StarGift.UniqueGift, window: Window) {
    WalletUI.walletMoveCollectibleToGifts(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, collectible: nil, slug: gift.slug, name: "\(gift.title) #\(gift.number)", window: window)
}

@available(macOS 10.15, *)
func showWallet(context: AccountContext, for window: Window, analyticsContext: AnalyticsContext, opensCollectibles: Bool = false) {
    WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window, analyticsContext: analyticsContext, opensCollectibles: opensCollectibles)
}

@available(macOS 10.15, *)
func walletProcessTonConnectUrl(_ url: String, context: AccountContext, walletContext: WalletContext, window: Window) {
    WalletUI.walletEnsureSigningAccess(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, window: window, next: {
        walletContext.processTonConnectUrl(url)
    })
}

func walletCopyAddress(_ address: String, context: AccountContext, window: Window) {
    WalletUI.walletCopyAddress(address, environment: makeAppWalletUIEnvironment(context), window: window)
}

@available(macOS 10.15, *)
func walletTonAddressActions(context: AccountContext, walletContext: WalletContext, address: String) -> Signal<WalletTonAddressActions?, NoError> {
    WalletUI.walletTonAddressActions(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, address: address)
}

@available(macOS 10.15, *)
func WalletSendController(context: AccountContext, walletContext: WalletContext, initialAddress: String? = nil, initialAmount: Int64? = nil) -> ModalViewController? {
    WalletUI.WalletSendController(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, initialAddress: initialAddress, initialAmount: initialAmount)
}

@available(macOS 10.15, *)
func WalletSendController(context: AccountContext, walletContext: WalletContext, peer: Peer, initialAmount: Int64? = nil, transferAnimation: WalletSendTransferAnimation? = nil, transferAnimationWillStart: ((String) -> Void)? = nil, completed: (() -> Void)? = nil) -> ModalViewController? {
    WalletUI.WalletSendController(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, initialAmount: initialAmount, transferAnimation: transferAnimation, transferAnimationWillStart: transferAnimationWillStart, completed: completed)
}

@available(macOS 10.15, *)
func showWalletSendMoney(context: AccountContext, walletContext: WalletContext, peer: Peer, analyticsContext: AnalyticsContext) {
    WalletUI.showWalletSendMoney(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, analyticsContext: analyticsContext)
}

@available(macOS 10.15, *)
func showWalletPeerBalance(context: AccountContext, walletContext: WalletContext, peer: Peer, morphSource: (() -> NSView?)? = nil, analyticsContext: AnalyticsContext) {
    WalletUI.showWalletPeerBalance(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, morphSource: morphSource, analyticsContext: analyticsContext)
}


func walletLogoutConfirmationText(context: AccountContext) -> Signal<String, NoError> {
    guard #available(macOS 10.15, *) else {
        return .single(L.account.confirmLogoutText)
    }
    return WalletUI.walletLogoutConfirmationText(walletContext: context.walletContext, appConfiguration: context.appConfiguration, defaultText: L.account.confirmLogoutText)
}

@available(macOS 10.15, *)
func WalletTransactionController(context: AccountContext, walletContext: WalletContext, subject: WalletTransactionSubject, origin: WalletTransactionOrigin = .wallet, decryptCommentOnOpen: Bool = false, onSuccess: (() -> Void)? = nil) -> ModalViewController? {
    WalletUI.WalletTransactionController(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, subject: subject, origin: origin, decryptCommentOnOpen: decryptCommentOnOpen, onSuccess: onSuccess)
}

@available(macOS 10.15, *)
func WalletTonConnectController(context: AccountContext, walletContext: WalletContext, subject: WalletTonConnectSubject, showConnectionSuccess: Bool, approve: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void, cancelled: @escaping () -> Void, closed: @escaping () -> Void) -> (LoomModalController, () -> Void)? {
    WalletUI.WalletTonConnectController(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, subject: subject, showConnectionSuccess: showConnectionSuccess, approve: approve, cancelled: cancelled, closed: closed)
}

@available(macOS 10.15, *)
func requestWalletPasscodeAuthorization(context: AccountContext?, request: WalletAuthorizationRequest) async throws -> PasscodeSession {
    try await WalletUI.requestWalletPasscodeAuthorization(context: context, request: request)
}

@available(macOS 10.15, *)
func preloadWalletPeerCard(context: AccountContext, card: WalletCard) {
    WalletUI.preloadWalletPeerCard(context: context, card: card)
}

@available(macOS 10.15, *)
func widgetWalletAvailable(_ context: AccountContext) -> Bool {
    WalletUI.widgetWalletAvailable(context)
}

@available(macOS 10.15, *)
func openWidgetWallet(context: AccountContext, message: Message, call: WidgetSandbox.WalletCall, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    WalletUI.openWidgetWallet(context: context, message: message, call: call, complete: complete)
}

@available(macOS 10.15, *)
func openProfileWidgetWallet(context: AccountContext, bot: TelegramUser, call: WidgetSandbox.WalletCall, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    WalletUI.openProfileWidgetWallet(context: context, bot: bot, call: call, complete: complete)
}
