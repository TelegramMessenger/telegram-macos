import ChatModeTypes
import XCTest
import TelegramCore
@testable import StarsUI

final class ProfileGiftQuickLookTests: XCTestCase {
    func testPurposeKeepsProfileGiftDetails() {
        let unique = StarGift.UniqueGift(id: 234, giftId: 1, title: "Desk Calendar", number: 234, slug: "DeskCalendar-234",
                                         owner: .address("owner"), attributes: [], availability: .init(issued: 1, total: 1000),
                                         giftAddress: "nft", resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                                         valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
                                         themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: 123)
        let gift = ProfileGiftsContext.State.StarGift(
            gift: .unique(unique), reference: .slug(slug: unique.slug), fromPeer: nil, date: 1,
            text: "For your profile", entities: [], nameHidden: true, savedToProfile: true,
            pinnedToTop: true, convertStars: 2, canUpgrade: true, canExportDate: 3, upgradeStars: 4,
            transferStars: 5, canTransferDate: 6, canResaleDate: 7, collectionIds: nil,
            prepaidUpgradeHash: "upgrade", upgradeSeparate: false, dropOriginalDetailsStars: 8,
            number: 234, isRefunded: true, canCraftAt: 9
        )
        let expected: Star_TransactionPurpose = .starGift(.init(
            gift: .unique(unique), convertStars: 2, text: "For your profile", entities: [],
            nameHidden: true, savedToProfile: true, converted: false, fromProfile: true, upgraded: false,
            prepaidUpgradeHash: "upgrade", transferStars: 5, canExportDate: 3, reference: .slug(slug: unique.slug),
            sender: nil, saverId: nil, canTransferDate: 6, canResaleDate: 7, dropOriginalDetailsStars: 8,
            canUpgrade: true, number: 234, isRefunded: true, canCraftAt: 9, craftChancePermille: 123, upgradeStars: 4
        ))
        XCTAssertEqual(profileGiftPurpose(gift, sender: nil, refunded: false).giftDetails?.isRefunded, false)
        XCTAssertEqual(profileGiftPurpose(gift, sender: gift.fromPeer, refunded: gift.isRefunded), expected)
    }
}

extension ProfileGiftQuickLookTests {
    func testTransactionPurposesWithoutGiftDetailsKeepTheirDefaults() {
        for purpose: Star_TransactionPurpose in [.payment, .gift, .tonGift, .unavailableGift] {
            XCTAssertNil(purpose.giftDetails)
        }
    }
}
