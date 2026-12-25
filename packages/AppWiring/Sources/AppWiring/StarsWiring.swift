import FeatureNavigation
import StarsUI
import TelegramContext

extension AppHooks {
    static func installStars() {
        StarsHooks.install(.init())
        StarsLoomScreens.register()
        AppActions.register(.starsOpenMarketplaceWallet) { context, window in context.showStars(currency: .ton, in: window) }
        AppActions.register(.starsCanManageOnchainGift) { _, _ in false }
        AppActions.register(.starsCanMakeOnchainGiftOffer) { _, _ in false }
        AppActions.register(.starsSendOnchainGiftOffer) { _, input in input.4?.finishPreparation() }
        AppActions.register(.starsDepositForOnchainGiftOffer) { _, _ in }
        AppActions.register(.starsBuyCraftGift) { _, _ in }
        AppActions.register(.starsPerformOnchainGiftAction) { _, _ in }
        AppActions.register(.starsGiftMoveToGiftsAction) { _, _ in nil }
    }
}
