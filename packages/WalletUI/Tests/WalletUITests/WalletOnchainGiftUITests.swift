import XCTest
import TelegramCore
import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletOnchainGiftUITests: WalletUITestCase {
    func testGiftOperationsAreDistinctAndKeepTheBackendDebitAndFeeSeparate() {
        let fixtures: [(WalletOnchainGiftAction, String, Int64, Int64)] = [
            (.buy, "Purchased", -1_500_000_001, 9_000_000),
            (.buy, "Sold", 1_425_000_000, 4_000_000),
            (.list, "Put on sale", -30_000_000, 7_000_000),
            (.delist, "Removed from sale", 1_000_000, 6_000_000),
        ]
        let transactions = fixtures.enumerated().map { index, fixture in
            WalletContext.Transaction(id: String(index), logicalTime: String(index), timestamp: 100,
                                      direction: fixture.2 > 0 ? .incoming : .outgoing,
                                      amount: fixture.2, fee: fixture.3, peer: .unsupported, comment: nil,
                                      onchainGiftAction: fixture.0)
        }
        let visible = walletVisibleTransactions(transactions)
        XCTAssertEqual(visible, transactions)
        for (transaction, fixture) in zip(visible, fixtures) {
            XCTAssertEqual(transaction.onchainGiftAction.map { walletOnchainGiftActionTitle($0, direction: transaction.direction) }, fixture.1)
            XCTAssertEqual(transaction.amount, fixture.2)
            XCTAssertEqual(transaction.fee, fixture.3)
        }
    }

    func testOfferCounterpartyUsesStageAndPreservesTheServerAddress() throws {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "escrow", counterpartyAddress: "server wallet")
        let owner = StarGift.UniqueGift.Owner.address("other wallet")
        let cases: [(WalletOnchainGiftAction, String)] = [
            (.offerCreate(offer, price: 10, amount: 12, serviceFee: 2, expiresAt: nil), "Recipient"),
            (.offerCancel(offer, price: 10, refundAmount: 9, fine: 0), "Recipient"),
            (.offerDecline(offer, price: nil, refundAmount: 10), "Seller"),
            (.offerExpire(offer, price: nil, refundAmount: 10), "Seller"),
            (.offerAccept(offer, isBuyer: true, price: 10, serviceFee: 2), "Seller"),
            (.offerAccept(offer, isBuyer: false, price: 10, serviceFee: 2), "Buyer"),
        ]
        for (action, title) in cases {
            let details = try XCTUnwrap(WalletOnchainGiftOfferDetails(action, giftOwner: owner, walletAddress: nil))
            XCTAssertEqual(details.counterpartyTitle, title)
            XCTAssertEqual(details.counterpartyAddress, "server wallet")
        }
    }

    func testOfferCounterpartyCanFallBackToAnotherGiftOwnersWallet() throws {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "escrow", counterpartyAddress: nil)
        let walletAddress = "UQAREREREREREREREREREREREREREREREREREREREREREbvW"
        let rawWalletAddress = "0:" + String(repeating: "11", count: 32)
        let owner = StarGift.UniqueGift.Owner.address(walletAddress)
        let declined = WalletOnchainGiftAction.offerDecline(offer, price: nil, refundAmount: 10)
        let accepted = WalletOnchainGiftAction.offerAccept(offer, isBuyer: false, price: 10, serviceFee: 2)
        XCTAssertEqual(WalletOnchainGiftOfferDetails(declined, giftOwner: owner, walletAddress: nil)?.counterpartyAddress, walletAddress)
        XCTAssertNil(WalletOnchainGiftOfferDetails(declined, giftOwner: owner, walletAddress: rawWalletAddress)?.counterpartyAddress)
        XCTAssertNil(WalletOnchainGiftOfferDetails(accepted, giftOwner: owner, walletAddress: nil)?.counterpartyAddress)
    }

    func testPositiveOnchainNetworkFeesStaySeparateFromGiftAmounts() {
        for testCase: (fee: Int64, result: WalletTransactionFeeDisplay) in [
            (1, .fee(1)), (7_000_000, .fee(7_000_000)), (0, .none)
        ] {
            for isOutgoing in [false, true] {
                XCTAssertEqual(
                    walletTransactionFeeDisplay(isPreview: false, displayedFee: nil, transactionFee: testCase.fee,
                                                isSelfTransfer: false, isOutgoing: isOutgoing, gasless: false,
                                                isOnchainGift: true),
                    testCase.result
                )
            }
        }
    }
}
