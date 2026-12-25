import AppWiring
import FeatureNavigation
import SettingsUI
import StarsUI
import TelegramContext
import TelegramEngineBackend
import XCTest

final class StarsAndSettingsWiringTests: XCTestCase {
    func testTheSettingsAreAnsweredForEveryApp() {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.settingsSelectVideoAvatar) && AppActions.isRegistered(.settingsShowAvatarConstructor))
        XCTAssertNil(AppHooks.settings().appUpdateState())
        guard case .other = (inAppLink.external(link: "https://telegram.org", false) as SettingsSearchInAppLinkValue).settingsSearchInAppLink else { return XCTFail("not a page") }
    }

    func testStarsAndPremiumAreAnsweredForEveryApp() {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit) && AppActions.isRegistered(.featureShowFileLimit) && AppActions.isRegistered(.featureShowMultigift))
        XCTAssertTrue(AppActions.isRegistered(.starsOpenMarketplaceWallet) && AppActions.isRegistered(.starsSendOnchainGiftOffer) && AppActions.isRegistered(.starsGiftMoveToGiftsAction))
        XCTAssertTrue(GiftOrder.self is any LoomGiftOrder.Type && PaymentSheet.self is any LoomPaymentHost.Type && StarReceipt.self is any LoomStarReceipt.Type)
    }
}
