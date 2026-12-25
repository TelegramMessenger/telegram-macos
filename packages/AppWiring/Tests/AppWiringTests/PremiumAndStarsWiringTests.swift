import AppWiring
import FeatureNavigation
import InputDataUI
import Postbox
import PremiumUI
import StarsUI
import TelegramContext
import TelegramCore
import XCTest

final class PremiumAndStarsWiringTests: WiringTestCase {
    private func sampleUniqueGift() -> StarGift.UniqueGift {
        StarGift.UniqueGift(
            id: 42, giftId: 7, title: "Plush Pepe", number: 42, slug: "PlushPepe-42",
            owner: .address("EQTest"), attributes: [], availability: .init(issued: 1, total: 100),
            giftAddress: "EQGift", resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
            valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
            themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
        )
    }

    func testAppHooksInstallsPremiumAndStarsActions() throws {
        let previousTitleProvider = FeaturePeerAvatars.peerDisplayTitleProvider
        defer {
            FeaturePeerAvatars.peerDisplayTitleProvider = previousTitleProvider
            AppHooks.install { nil }
        }

        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowFileLimit)
        AppActions.unregister(.featureShowPremiumLimit)
        AppActions.unregister(.featureShowMultigift)
        AppActions.unregister(.starsOpenMarketplaceWallet)
        AppActions.unregister(.starsCanManageOnchainGift)
        AppActions.unregister(.starsCanMakeOnchainGiftOffer)
        AppActions.unregister(.starsSendOnchainGiftOffer)
        AppActions.unregister(.starsDepositForOnchainGiftOffer)
        AppActions.unregister(.starsBuyCraftGift)
        AppActions.unregister(.starsPerformOnchainGiftAction)
        AppActions.unregister(.starsGiftMoveToGiftsAction)
        FeaturePeerAvatars.peerDisplayTitleProvider = nil

        AppHooks.install { nil }

        XCTAssertTrue(AppActions.isRegistered(.featureFileSizeLimitExceed))
        XCTAssertTrue(AppActions.isRegistered(.featureShowFileLimit))
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit))
        XCTAssertTrue(AppActions.isRegistered(.featureShowMultigift))
        XCTAssertNotNil(FeaturePeerAvatars.peerDisplayTitleProvider)
        let user = TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7)),
            accessHash: nil, firstName: "Alice", lastName: "Smith", username: nil,
            phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
        XCTAssertEqual(FeaturePeerAvatars.peerDisplayTitleProvider?(user), "Alice Smith")
        XCTAssertTrue(AppActions.isRegistered(.starsOpenMarketplaceWallet))
        XCTAssertTrue(AppActions.isRegistered(.starsCanManageOnchainGift))
        XCTAssertTrue(AppActions.isRegistered(.starsCanMakeOnchainGiftOffer))
        XCTAssertTrue(AppActions.isRegistered(.starsSendOnchainGiftOffer))
        XCTAssertTrue(AppActions.isRegistered(.starsDepositForOnchainGiftOffer))
        XCTAssertTrue(AppActions.isRegistered(.starsBuyCraftGift))
        XCTAssertTrue(AppActions.isRegistered(.starsPerformOnchainGiftAction))
        XCTAssertTrue(AppActions.isRegistered(.starsGiftMoveToGiftsAction))

        watch("stars.list")
        let context = try account()
        let gift = sampleUniqueGift()

        XCTAssertNotNil(AppActions.perform(.starsOpenMarketplaceWallet, context, window))
        XCTAssertEqual(OpenedScreen.opened.map(\.id), ["stars.list"])
        let currency: CurrencyAmount.Currency? = OpenedScreen.opened.first?.native("currency")
        XCTAssertEqual(currency, .ton)

        XCTAssertEqual(AppActions.perform(.starsCanManageOnchainGift, context, gift), false)
        XCTAssertEqual(AppActions.perform(.starsCanMakeOnchainGiftOffer, context, gift), false)
        let moveAction = AppActions.perform(.starsGiftMoveToGiftsAction, context, (window, gift))
        XCTAssertNotNil(moveAction)
        XCTAssertNil(moveAction ?? nil)

        var finishedPreparation = false
        let form = StarGiftOnchainOfferFundingForm(finishPreparation: { finishedPreparation = true })
        XCTAssertNotNil(AppActions.perform(.starsSendOnchainGiftOffer, context, (window, gift, 1_000_000_000, 86_400, form)))
        XCTAssertTrue(finishedPreparation)

        XCTAssertNotNil(AppActions.perform(.starsDepositForOnchainGiftOffer, context, (window, 500)))
        XCTAssertNotNil(AppActions.perform(.starsBuyCraftGift, context, (window, gift, { _ in XCTFail("unexpected buy callback") })))
        XCTAssertNotNil(AppActions.perform(.starsPerformOnchainGiftAction, context, (window, gift, .cancel, { _ in XCTFail("unexpected submit") }, { _ in XCTFail("unexpected error") })))
    }
}
