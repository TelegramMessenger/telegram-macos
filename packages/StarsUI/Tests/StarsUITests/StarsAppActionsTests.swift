import XCTest
import AppAnalytics
import ChatModeTypes
import SwiftSignalKit
import PlatformServices; import Colors
import TelegramContext
import TelegramCore
@testable import StarsUI

final class StarsAppActionsTests: EnglishTestCase {
    override func tearDown() {
        AppActions.unregister(.starsGiftTransferBlockchainOption)
        AppActions.unregister(.starsCanManageOnchainGift)
        AppActions.unregister(.starsCanMakeOnchainGiftOffer)
        AppActions.unregister(.starsOpenMarketplaceWallet)
        AppActions.unregister(.starsDepositForOnchainGiftOffer)
        AppActions.unregister(.starsSendOnchainGiftOffer)
        AppActions.unregister(.starsPerformOnchainGiftAction)
        AppActions.unregister(.starsGiftMoveToGiftsAction)
        super.tearDown()
    }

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
        XCTAssertTrue(AppActions.isRegistered(.starsCanManageOnchainGift))
        XCTAssertTrue(AppActions.isRegistered(.starsPerformOnchainGiftAction))
    }

    func testGiftTransferRejectsGroupChannelsButAcceptsBroadcastChannels() {
        func channel(_ info: TelegramChannelInfo) -> EnginePeer {
            EnginePeer(TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)), accessHash: nil,
                title: "Test", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info,
                flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
                linkedMonoforumId: nil))
        }
        XCTAssertFalse(giftTransferRecipientIsAllowed(channel(.group(.init(flags: [])))))
        XCTAssertTrue(giftTransferRecipientIsAllowed(channel(.broadcast(.init(flags: [])))))
    }
}
