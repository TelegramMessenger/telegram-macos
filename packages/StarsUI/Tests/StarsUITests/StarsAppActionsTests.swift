import Cocoa
import XCTest
import AppAnalytics
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import Postbox
import SwiftSignalKit
import TGUIKit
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
        AppActions.unregister(.starsWearGiftBoostLevel)
        AppActions.unregister(.starsOpenBoostForWear)
        AppActions.unregister(.starsOpenInviteHash)
        AppActions.unregister(.starsShowEmojiPicker)
        AppActions.unregister(.starsOpenPeerInfo)
        AppActions.unregister(.starsOpenGiftsProfile)
        AppActions.unregister(.starsApplyMessageEntities)
        AppActions.unregister(.starsApplyGiftMessagePreviewEntities)
        AppActions.unregister(.starsShareLink)
        AppActions.unregister(.starsOpenLink)
        AppActions.unregister(.starsOpenMiniApp)
        AppActions.unregister(.starsMakeAvatarMenuItem)
        AppActions.unregister(.starsGiftTransferBlockchainOption)
        AppActions.unregister(.starsCanManageOnchainGift)
        AppActions.unregister(.starsCanMakeOnchainGiftOffer)
        AppActions.unregister(.starsMarketplaceGramBalance)
        AppActions.unregister(.starsOpenMarketplaceWallet)
        AppActions.unregister(.starsOnchainGiftOfferBalance)
        AppActions.unregister(.starsDepositForOnchainGiftOffer)
        AppActions.unregister(.starsSendOnchainGiftOffer)
        AppActions.unregister(.starsResolveOnchainGiftOffer)
        AppActions.unregister(.starsPerformOnchainGiftAction)
        AppActions.unregister(.starsGiftMoveToGiftsAction)
        AppActions.unregister(.starsSelectContact)
        AppActions.unregister(.starsOpenStarMonetization)
        AppActions.unregister(.starsShowGalleryMedia)
        AppActions.unregister(.starsUpdateBirthday)
        AppActions.unregister(.starsOpenAffiliatePeer)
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
        XCTAssertEqual(AppAction<Void, Int32>.starsWearGiftBoostLevel.name, "stars.wearGiftBoostLevel")
        XCTAssertEqual(AppAction<(Peer, ChannelBoostStatus?, MyBoostStatus?, Window), Void>.starsOpenBoostForWear.name, "stars.openBoostForWear")
        XCTAssertEqual(AppAction<(String, (PeerId) -> Void), Void>.starsOpenInviteHash.name, "stars.openInviteHash")
        XCTAssertEqual(AppAction<(Control, (TelegramMediaFile, String) -> Void, (String) -> Void), Void>.starsShowEmojiPicker.name, "stars.showEmojiPicker")
        XCTAssertEqual(AppAction<PeerId, Void>.starsOpenPeerInfo.name, "stars.openPeerInfo")
        XCTAssertEqual(AppAction<(PeerId, ProfileGiftsContext?), Void>.starsOpenGiftsProfile.name, "stars.openGiftsProfile")
        XCTAssertEqual(AppAction<([MessageTextEntity], String, CGFloat, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, NSColor?, Bool, Bool), NSAttributedString>.starsApplyMessageEntities.name, "stars.applyMessageEntities")
        XCTAssertEqual(AppAction<([MessageTextEntity], String), NSAttributedString>.starsApplyGiftMessagePreviewEntities.name, "stars.applyGiftMessagePreviewEntities")
        XCTAssertEqual(AppAction<(String, Window), Void>.starsShareLink.name, "stars.shareLink")
        XCTAssertEqual(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Void>.starsOpenLink.name, "stars.openLink")
        XCTAssertEqual(AppAction<EnginePeer, Void>.starsOpenMiniApp.name, "stars.openMiniApp")
        XCTAssertEqual(AppAction<Peer, ContextMenuItem?>.starsMakeAvatarMenuItem.name, "stars.makeAvatarMenuItem")
        XCTAssertEqual(AppAction<(Window, StarGift.UniqueGift, StarGiftReference, ProfileGiftsContext, AnalyticsContext), (title: String, icon: NSImage, action: () -> Void)?>.starsGiftTransferBlockchainOption.name, "stars.giftTransferBlockchainOption")
        XCTAssertEqual(AppAction<StarGift.UniqueGift, Bool>.starsCanManageOnchainGift.name, "stars.canManageOnchainGift")
        XCTAssertEqual(AppAction<StarGift.UniqueGift, Bool>.starsCanMakeOnchainGiftOffer.name, "stars.canMakeOnchainGiftOffer")
        XCTAssertEqual(AppAction<Void, Signal<Int64, NoError>?>.starsMarketplaceGramBalance.name, "stars.marketplaceGramBalance")
        XCTAssertEqual(AppAction<Window, Void>.starsOpenMarketplaceWallet.name, "stars.openMarketplaceWallet")
        XCTAssertEqual(AppAction<Void, Signal<Int64?, NoError>>.starsOnchainGiftOfferBalance.name, "stars.onchainGiftOfferBalance")
        XCTAssertEqual(AppAction<(Window, Int64), Void>.starsDepositForOnchainGiftOffer.name, "stars.depositForOnchainGiftOffer")
        XCTAssertEqual(AppAction<(Window, StarGift.UniqueGift, Int64, Int32, StarGiftOnchainOfferFundingForm?), Void>.starsSendOnchainGiftOffer.name, "stars.sendOnchainGiftOffer")
        XCTAssertEqual(AppAction<(MessageId, StarGiftOnchainOfferDecision), Void>.starsResolveOnchainGiftOffer.name, "stars.resolveOnchainGiftOffer")
        XCTAssertEqual(AppAction<(Window, StarGift.UniqueGift, StarGiftOnchainSaleAction, (@escaping () -> Void) -> Void, (StarGiftOnchainSaleError) -> Void), Void>.starsPerformOnchainGiftAction.name, "stars.performOnchainGiftAction")
        XCTAssertEqual(AppAction<(Window, StarGift.UniqueGift), (() -> Void)?>.starsGiftMoveToGiftsAction.name, "stars.giftMoveToGiftsAction")
        XCTAssertEqual(AppAction<(Window, String, ([PeerId]) -> Signal<Bool, NoError>), Signal<[PeerId], NoError>>.starsSelectContact.name, "stars.selectContact")
        XCTAssertEqual(AppAction<(PeerId, StarsRevenueStatsContext?), Void>.starsOpenStarMonetization.name, "stars.openStarMonetization")
        XCTAssertEqual(AppAction<([Media], Message, InteractionContentViewProtocol?), Void>.starsShowGalleryMedia.name, "stars.showGalleryMedia")
        XCTAssertEqual(AppAction<Date, Void>.starsUpdateBirthday.name, "stars.updateBirthday")
        XCTAssertEqual(AppAction<(PeerId, Bool), Void>.starsOpenAffiliatePeer.name, "stars.openAffiliatePeer")
        AppActions.register(.starsOpenChat) { _, _ in }
        AppActions.register(.starsWearGiftBoostLevel) { _, _ in 0 }
        AppActions.register(.starsCanManageOnchainGift) { _, _ in false }
        AppActions.register(.starsResolveOnchainGiftOffer) { _, _ in }
        AppActions.register(.starsPerformOnchainGiftAction) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.starsOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.starsWearGiftBoostLevel))
        XCTAssertTrue(AppActions.isRegistered(.starsCanManageOnchainGift))
        XCTAssertTrue(AppActions.isRegistered(.starsResolveOnchainGiftOffer))
        XCTAssertTrue(AppActions.isRegistered(.starsPerformOnchainGiftAction))
    }
}
