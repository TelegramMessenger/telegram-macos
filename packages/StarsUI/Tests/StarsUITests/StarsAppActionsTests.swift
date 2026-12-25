import XCTest
import AppAnalytics
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices; import Colors
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils
@testable import StarsUI

final class StarsAppActionsTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    override func tearDown() {
        AppActions.unregister(.starsOpenChat)
        AppActions.unregister(.starsOpenChatAt)
        AppActions.unregister(.starsOpenChatIfNotCurrent)
        AppActions.unregister(.starsOpenPeerInfo)
        AppActions.unregister(.starsOpenGiftsProfile)
        AppActions.unregister(.starsOpenLink)
        AppActions.unregister(.starsGiftTransferBlockchainOption)
        AppActions.unregister(.starsCanManageOnchainGift)
        AppActions.unregister(.starsCanMakeOnchainGiftOffer)
        AppActions.unregister(.starsOpenMarketplaceWallet)
        AppActions.unregister(.starsDepositForOnchainGiftOffer)
        AppActions.unregister(.starsSendOnchainGiftOffer)
        AppActions.unregister(.starsPerformOnchainGiftAction)
        AppActions.unregister(.starsGiftMoveToGiftsAction)
        AppActions.unregister(.starsSelectContact)
        AppActions.unregister(.starsShowGalleryMedia)
        super.tearDown()
    }

    func testPurchaseInstallerRegistersBothPurchaseActions() {
        StarsHooks.installPurchaseAppActions()
        defer {
            AppActions.unregister(.featureShowStarsPurchase)
            AppActions.unregister(.featureShowStarsPurchaseForStoryReply)
        }
        XCTAssertTrue(AppActions.isRegistered(.featureShowStarsPurchase))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStarsPurchaseForStoryReply))
    }

    func testStarsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId, ChatInitialAction?), Void>.starsOpenChat.name, "stars.openChat")
        XCTAssertEqual(AppAction<MessageId, Void>.starsOpenChatAt.name, "stars.openChatAt")
        XCTAssertEqual(AppAction<PeerId, Void>.starsOpenChatIfNotCurrent.name, "stars.openChatIfNotCurrent")
        XCTAssertEqual(AppAction<PeerId, Void>.starsOpenPeerInfo.name, "stars.openPeerInfo")
        XCTAssertEqual(AppAction<(PeerId, ProfileGiftsContext?), Void>.starsOpenGiftsProfile.name, "stars.openGiftsProfile")
        XCTAssertEqual(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Void>.starsOpenLink.name, "stars.openLink")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift, StarGiftReference, ProfileGiftsContext, AnalyticsContext), (title: String, icon: String, action: () -> Void)?>.starsGiftTransferBlockchainOption.name, "stars.giftTransferBlockchainOption")
        XCTAssertEqual(AppAction<StarGift.UniqueGift, Bool>.starsCanManageOnchainGift.name, "stars.canManageOnchainGift")
        XCTAssertEqual(AppAction<StarGift.UniqueGift, Bool>.starsCanMakeOnchainGiftOffer.name, "stars.canMakeOnchainGiftOffer")
        XCTAssertEqual(AppAction<PlatformWindow, Void>.starsOpenMarketplaceWallet.name, "stars.openMarketplaceWallet")
        XCTAssertEqual(AppAction<(PlatformWindow, Int64), Void>.starsDepositForOnchainGiftOffer.name, "stars.depositForOnchainGiftOffer")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift, Int64, Int32, StarGiftOnchainOfferFundingForm?), Void>.starsSendOnchainGiftOffer.name, "stars.sendOnchainGiftOffer")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift, StarGiftOnchainSaleAction, (@escaping () -> Void) -> Void, (StarGiftOnchainSaleError) -> Void), Void>.starsPerformOnchainGiftAction.name, "stars.performOnchainGiftAction")
        XCTAssertEqual(AppAction<(PlatformWindow, StarGift.UniqueGift), (() -> Void)?>.starsGiftMoveToGiftsAction.name, "stars.giftMoveToGiftsAction")
        XCTAssertEqual(AppAction<(PlatformWindow, String, ([PeerId]) -> Signal<Bool, NoError>), Signal<[PeerId], NoError>>.starsSelectContact.name, "stars.selectContact")
        XCTAssertEqual(AppAction<([Media], Message, InteractionContentViewProtocol?), Void>.starsShowGalleryMedia.name, "stars.showGalleryMedia")
        AppActions.register(.starsOpenChat) { _, _ in }
        AppActions.register(.starsCanManageOnchainGift) { _, _ in false }
        AppActions.register(.starsPerformOnchainGiftAction) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.starsOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.starsCanManageOnchainGift))
        XCTAssertTrue(AppActions.isRegistered(.starsPerformOnchainGiftAction))
    }
}
