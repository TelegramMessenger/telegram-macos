import TelegramCore
import XCTest
import LoomCore
@testable import StarsUI

final class GiftOptionEqualityTests: XCTestCase {
    func testPreviewPreservesTheGiftAndChangesTheCardCacheKey() {
        StarsTestTheme.install()
        let file = starsBundleStickerFile("gift")
        let gift = StarGift.Gift(
            id: 7, title: nil, file: file, price: 50, convertStars: 8,
            availability: .init(remains: 0, total: 100, resale: 12, minResaleStars: 125),
            soldOut: .init(firstSale: 1, lastSale: 2), flags: [.requiresPremium], upgradeStars: nil,
            releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil,
            auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil
        )
        let option = GiftCardAsset.initialize(gift)
        XCTAssertEqual(option, GiftCardAsset.initialize(gift))
        XCTAssertNotEqual(option, GiftCardAsset.initialize(gift, preview: true))
        XCTAssertFalse(option.preview)
        XCTAssertTrue(GiftCardAsset.initialize(gift, preview: true).preview)
        XCTAssertEqual(option.nativeStarGift, gift)

        checkConvertedGift(.generic(gift))
    }

    private func checkConvertedGift(_ gift: StarGift) {
        let profile = ProfileGiftsContext.State.StarGift(gift: gift, reference: nil, fromPeer: nil, date: 0,
            text: nil, entities: nil, nameHidden: true, savedToProfile: false, pinnedToTop: false, convertStars: nil,
            canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: 4, canTransferDate: 1, canResaleDate: 2,
            collectionIds: nil, prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil,
            number: nil, isRefunded: true, canCraftAt: nil)
        let details = profileGiftPurpose(profile, sender: nil, refunded: profile.isRefunded).giftDetails
        XCTAssertEqual(details?.convertStars, 0)
        XCTAssertEqual(details?.converted, true)
        XCTAssertEqual(details?.nameHidden, false)
        XCTAssertEqual(details?.isRefunded, true)
        XCTAssertNil(details?.transferStars)
        XCTAssertNil(details?.canTransferDate)
        XCTAssertNil(details?.canResaleDate)
    }
}
