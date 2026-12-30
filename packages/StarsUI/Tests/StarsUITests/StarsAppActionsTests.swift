import XCTest
import AppAnalytics
import ChatModeTypes
import SwiftSignalKit
import PlatformServices; import Colors
import TelegramContext
import TelegramCore
@testable import StarsUI

final class StarsAppActionsTests: EnglishTestCase {
    func testStarsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift, StarGiftReference, ProfileGiftsContext, AnalyticsContext, MetaDisposable), (title: String, icon: String, action: () -> Void)?>.starsGiftTransferBlockchainOption.name, "stars.giftTransferBlockchainOption")
        XCTAssertEqual(AppAction<StarGift.UniqueGift, Bool>.starsCanManageOnchainGift.name, "stars.canManageOnchainGift")
        XCTAssertEqual(AppAction<StarGift.UniqueGift, Bool>.starsCanMakeOnchainGiftOffer.name, "stars.canMakeOnchainGiftOffer")
        XCTAssertEqual(AppAction<PlatformWindow, Void>.starsOpenMarketplaceWallet.name, "stars.openMarketplaceWallet")
        XCTAssertEqual(AppAction<(PlatformWindow, Int64), Void>.starsDepositForOnchainGiftOffer.name, "stars.depositForOnchainGiftOffer")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift, Int64, Int32, StarGiftOnchainOfferFundingForm?), Void>.starsSendOnchainGiftOffer.name, "stars.sendOnchainGiftOffer")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift, StarGiftOnchainSaleAction, (@escaping () -> Void) -> Void, (StarGiftOnchainSaleError) -> Void), Void>.starsPerformOnchainGiftAction.name, "stars.performOnchainGiftAction")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift), (() -> Void)?>.starsGiftMoveToGiftsAction.name, "stars.giftMoveToGiftsAction")
        AppActions.register(.starsCanManageOnchainGift) { _, _ in false }
        AppActions.register(.starsPerformOnchainGiftAction) { _, _ in }
        defer {
            AppActions.unregister(.starsCanManageOnchainGift)
            AppActions.unregister(.starsPerformOnchainGiftAction)
        }
        XCTAssertTrue(AppActions.isRegistered(.starsCanManageOnchainGift))
        XCTAssertTrue(AppActions.isRegistered(.starsPerformOnchainGiftAction))
    }
}
