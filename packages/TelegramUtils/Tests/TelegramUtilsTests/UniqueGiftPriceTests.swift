import TelegramCore
import TelegramUtils
import XCTest

final class UniqueGiftPriceTests: XCTestCase {
    private func gift(stars: Int64? = nil, ton: Int64? = nil, onlyTon: Bool = false, flags: StarGift.UniqueGift.Flags = []) -> StarGift.UniqueGift {
        let prices = [stars.map { CurrencyAmount(amount: .init(value: $0, nanos: 0), currency: .stars) }, ton.map { CurrencyAmount(amount: .init(value: $0, nanos: 0), currency: .ton) }]
        return StarGift.UniqueGift(id: 9, giftId: 1, title: "Desk Calendar", number: 9, slug: "DeskCalendar-9", owner: .name("Alice"), attributes: [], availability: .init(issued: 1, total: 100),
                                   giftAddress: nil, resellAmounts: prices.compactMap { $0 }, resellForTonOnly: onlyTon, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil,
                                   flags: flags, themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
    }

    func testTheCurrencyOfTheSellerNamesThePrice() {
        XCTAssertEqual(gift(stars: 500, ton: 7).resell?.currency, .stars)
        XCTAssertEqual(gift(stars: 500, ton: 7, onlyTon: true).resell?.currency, .ton)
        XCTAssertNil(gift().resell)
    }

    func testAnAppThatSellsForStarsListsOnlyGiftsWithAPriceInStars() {
        for listed in [gift(), gift(ton: 7), gift(stars: 500, onlyTon: true), gift(stars: 0)] {
            XCTAssertFalse(listed.allowsResaleListing(onlyForStars: true))
            XCTAssertTrue(listed.allowsResaleListing(onlyForStars: false))
        }
        XCTAssertTrue(gift(stars: 500, ton: 7).allowsResaleListing(onlyForStars: true))
    }
}
