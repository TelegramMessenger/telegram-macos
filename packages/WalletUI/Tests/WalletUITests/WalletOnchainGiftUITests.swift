import XCTest
import LoomCore
import TelegramCore
import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletOnchainGiftUITests: WalletUITestCase {
    func testGiftOperationsAreDistinctAndKeepTheBackendDebitAndFeeSeparate() {
        let fixtures: [(WalletOnchainGiftAction, String, Int64, Int64, String)] = [
            (.buy, "Purchased", -1_500_000_001, 9_000_000, "purchased"),
            (.buy, "Sold", 1_425_000_000, 4_000_000, "sold"),
            (.list, "Put on sale", -30_000_000, 7_000_000, "listed"),
            (.delist, "Removed from sale", 1_000_000, 6_000_000, "delisted"),
        ]
        let transactions = fixtures.enumerated().map { index, fixture in
            WalletContext.Transaction(id: String(index), logicalTime: String(index), timestamp: 100,
                                      direction: fixture.2 > 0 ? .incoming : .outgoing,
                                      amount: fixture.2, fee: fixture.3, peer: .unsupported, comment: nil,
                                      onchainGiftAction: fixture.0)
        }
        XCTAssertTrue(transactions.allSatisfy(\.isVisibleInWalletHistory))
        let presentation = WalletHomeTestRow()
        for (transaction, fixture) in zip(transactions, fixtures) {
            let row = presentation.resolve([
                "operation": ["kind": .string(fixture.4)],
                "peer": .record(["kind": "unsupported"]), "decimal": ".", "grouping": ",",
                "direction": transaction.direction == .incoming ? "incoming" : "outgoing",
                "rawAmount": .int(Int(transaction.amount))
            ])
            XCTAssertEqual(row?["title"]?.asString, fixture.1)
            XCTAssertEqual(transaction.amount, fixture.2)
            XCTAssertEqual(transaction.fee, fixture.3)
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
