import XCTest
import TelegramCore
import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletOnchainGiftUITests: WalletUITestCase {
    func testGiftOperationsAreDistinctAndKeepTheBackendDebitAndFeeSeparate() {
        let fixtures: [(action: WalletOnchainGiftAction, amount: Int64, fee: Int64)] = [
            (.buy, -1_500_000_001, 9_000_000),
            (.buy, 1_425_000_000, 4_000_000),
            (.list, -30_000_000, 7_000_000),
            (.delist, 1_000_000, 6_000_000),
        ]
        let transactions = fixtures.enumerated().map { index, fixture in
            WalletContext.Transaction(id: String(index), logicalTime: String(index), timestamp: 100,
                                      direction: fixture.amount > 0 ? .incoming : .outgoing,
                                      amount: fixture.amount, fee: fixture.fee, peer: .unsupported, comment: nil,
                                      onchainGiftAction: fixture.action)
        }
        XCTAssertTrue(transactions.allSatisfy(\.isVisibleInWalletHistory))
        for (transaction, fixture) in zip(transactions, fixtures) {
            XCTAssertEqual(transaction.onchainGiftAction, fixture.action)
            XCTAssertEqual(transaction.amount, fixture.amount)
            XCTAssertEqual(transaction.fee, fixture.fee)
        }
    }
    func testCraftGiftRequiresFreshWalletInventory() {
        let item = WalletContext.Collectible(address: "nft", name: "Bear", kind: .gift, giftSlug: "Bear-1")
        let other = WalletContext.Collectible(address: "other", name: "Bear", kind: .username, giftSlug: "Bear-1")
        func inventory(_ refreshing: Bool) -> WalletContext.CollectiblesState {
            .init(items: [other, item], nextOffset: nil, generation: 4, isRefreshing: refreshing, isLoadingMore: false, error: nil)
        }
        XCTAssertNil(inventory(false).craftGift(slug: "Bear-1", after: 4))
        XCTAssertNil(inventory(true).craftGift(slug: "Bear-1", after: 3))
        XCTAssertNil(inventory(false).craftGift(slug: "Bear-2", after: 3))
        XCTAssertEqual(inventory(false).craftGift(slug: "Bear-1", after: 3), item)
    }
}
