import XCTest
import TelegramCore
import WalletContext
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletOnchainGiftUITests: XCTestCase {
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

    func testSalePriceChangesReadLikeSubmodule() {
        let listed = WalletOnchainGiftAction.changePrice(oldPrice: nil, newPrice: 13_000_000_000)
        let repriced = WalletOnchainGiftAction.changePrice(oldPrice: 13_000_000_000, newPrice: 14_000_000_000)
        XCTAssertEqual(walletOnchainGiftActionTitle(listed, direction: .outgoing), "Put on sale for 13 Gram")
        XCTAssertEqual(walletOnchainGiftActionTitle(repriced, direction: .outgoing), "Repriced to 14 Gram")
        XCTAssertEqual(walletOnchainGiftActionStatus(listed, direction: .outgoing), "Put on sale")
        XCTAssertEqual(walletOnchainGiftActionStatus(repriced, direction: .outgoing), "Repriced")
        XCTAssertEqual(walletOnchainGiftActionStatus(.delist, direction: .incoming), "Removed from sale")
    }

    func testEveryGiftActionHasTheSubmoduleAvatar() {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "escrow", counterpartyAddress: nil)
        let cases: [(WalletOnchainGiftAction, WalletContext.Transaction.Direction, WalletContext.Transaction.Direction, Bool)] = [
            (.buy, .outgoing, .outgoing, true),
            (.buy, .incoming, .incoming, true),
            (.offerAccept(offer, isBuyer: true, price: 10, serviceFee: 0), .incoming, .outgoing, true),
            (.offerAccept(offer, isBuyer: false, price: 10, serviceFee: 0), .incoming, .incoming, true),
            (.list, .outgoing, .outgoing, false),
            (.changePrice(oldPrice: nil, newPrice: 10), .outgoing, .outgoing, false),
            (.changePrice(oldPrice: 10, newPrice: 12), .incoming, .outgoing, false),
            (.offerCreate(offer, price: 10, amount: 12, serviceFee: 2, expiresAt: nil), .outgoing, .outgoing, false),
            (.delist, .outgoing, .incoming, false),
            (.offerCancel(offer, price: nil, refundAmount: 0, fine: nil), .outgoing, .incoming, false),
            (.offerDecline(offer, price: nil, refundAmount: 10), .incoming, .incoming, false),
            (.offerExpire(offer, price: nil, refundAmount: 10), .incoming, .incoming, false),
        ]
        for (action, direction, avatarDirection, showsExchange) in cases {
            let style = walletOnchainGiftAvatarStyle(action, direction: direction)
            XCTAssertEqual(style.direction, avatarDirection, "\(action)")
            XCTAssertEqual(style.showsExchange, showsExchange, "\(action)")
            XCTAssertNotNil(walletTransactionAvatarImage(direction: style.direction, showsExchange: style.showsExchange), "\(action)")
        }
    }

    func testOfferReceiptShowsOnlyTheStagesFigures() throws {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "escrow", counterpartyAddress: "seller")
        let created = try XCTUnwrap(WalletOnchainGiftOfferDetails(.offerCreate(offer, price: 708_000_000_000, amount: 722_660_000_000, serviceFee: 14_160_000_000, expiresAt: 1_000), giftOwner: nil, walletAddress: nil))
        XCTAssertEqual(created.expiresAt, 1_000)
        XCTAssertNil(created.price)
        XCTAssertNil(created.serviceFee)
        XCTAssertNil(created.fine)

        let accepted = try XCTUnwrap(WalletOnchainGiftOfferDetails(.offerAccept(offer, isBuyer: false, price: 708_000_000_000, serviceFee: 14_160_000_000), giftOwner: nil, walletAddress: nil))
        XCTAssertEqual(accepted.price, 708_000_000_000)
        XCTAssertEqual(accepted.serviceFee, 14_160_000_000)
        XCTAssertEqual(accepted.serviceFeePercentText, "(2%)")
        XCTAssertNil(accepted.expiresAt)
        let fractional = try XCTUnwrap(WalletOnchainGiftOfferDetails(.offerAccept(offer, isBuyer: true, price: 1_000, serviceFee: 15), giftOwner: nil, walletAddress: nil))
        XCTAssertEqual(fractional.serviceFeePercentText, "(1\(walletDecimalSeparator)5%)")
        let free = try XCTUnwrap(WalletOnchainGiftOfferDetails(.offerAccept(offer, isBuyer: true, price: 1_000, serviceFee: 0), giftOwner: nil, walletAddress: nil))
        XCTAssertNil(free.serviceFee)
        XCTAssertNil(free.serviceFeePercentText)

        XCTAssertEqual(WalletOnchainGiftOfferDetails(.offerCancel(offer, price: 10, refundAmount: 9, fine: 0), giftOwner: nil, walletAddress: nil)?.fine, 0)
        XCTAssertNil(WalletOnchainGiftOfferDetails(.offerCancel(offer, price: 10, refundAmount: 9, fine: nil), giftOwner: nil, walletAddress: nil)?.fine)
        for action in [WalletOnchainGiftAction.offerDecline(offer, price: 10, refundAmount: 10), .offerExpire(offer, price: 10, refundAmount: 10)] {
            let details = try XCTUnwrap(WalletOnchainGiftOfferDetails(action, giftOwner: nil, walletAddress: nil))
            XCTAssertNil(details.price)
            XCTAssertNil(details.serviceFee)
            XCTAssertNil(details.fine)
            XCTAssertNil(details.expiresAt)
        }
    }

    func testReceiptAmountHeaderHidesZeroAndSaleManagement() {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "escrow", counterpartyAddress: "seller")
        let buyerAccepted = WalletOnchainGiftAction.offerAccept(offer, isBuyer: true, price: 10, serviceFee: 1)
        XCTAssertFalse(walletTransactionShowsAmount(kind: .transfer, giftAction: buyerAccepted, amount: 0, hasHeroCollectible: true))
        XCTAssertFalse(walletTransactionShowsAmount(kind: .transfer, giftAction: buyerAccepted, amount: 0, hasHeroCollectible: false))
        XCTAssertTrue(walletTransactionShowsAmount(kind: .transfer, giftAction: .offerAccept(offer, isBuyer: false, price: 10, serviceFee: 1), amount: 10, hasHeroCollectible: true))
        XCTAssertTrue(walletTransactionShowsAmount(kind: .transfer, giftAction: .offerCreate(offer, price: 10, amount: 12, serviceFee: 1, expiresAt: nil), amount: -12, hasHeroCollectible: true))
        XCTAssertTrue(walletTransactionShowsAmount(kind: .transfer, giftAction: .buy, amount: -7, hasHeroCollectible: true))
        for action in [WalletOnchainGiftAction.list, .delist, .changePrice(oldPrice: nil, newPrice: 10), .changePrice(oldPrice: 10, newPrice: 12)] {
            XCTAssertFalse(walletTransactionShowsAmount(kind: .transfer, giftAction: action, amount: -30_000_000, hasHeroCollectible: true), "\(action)")
            XCTAssertTrue(walletTransactionShowsAmount(kind: .transfer, giftAction: action, amount: -30_000_000, hasHeroCollectible: false), "\(action)")
        }
        XCTAssertTrue(walletTransactionShowsAmount(kind: .transfer, giftAction: nil, amount: 0, hasHeroCollectible: false))
        XCTAssertFalse(walletTransactionShowsAmount(kind: .transfer, giftAction: nil, amount: 5, hasHeroCollectible: true))
        XCTAssertFalse(walletTransactionShowsAmount(kind: .keyChange, giftAction: nil, amount: 5, hasHeroCollectible: false))
    }

    func testReceiptCounterpartyNamesTheSellerOrHidesTheRow() throws {
        let walletAddress = "UQAREREREREREREREREREREREREREREREREREREREREREbvW"
        for action in [WalletOnchainGiftAction.list, .delist, .changePrice(oldPrice: nil, newPrice: 10), .changePrice(oldPrice: 10, newPrice: 12)] {
            let seller = walletOnchainGiftCounterparty(action, direction: .outgoing, offer: nil, counterpartyAddress: nil, walletAddress: walletAddress)
            XCTAssertEqual(seller?.title, "Seller", "\(action)")
            XCTAssertEqual(seller?.address, walletAddress, "\(action)")
            XCTAssertNil(walletOnchainGiftCounterparty(action, direction: .outgoing, offer: nil, counterpartyAddress: nil, walletAddress: nil), "\(action)")
        }
        XCTAssertNil(walletOnchainGiftCounterparty(.buy, direction: .outgoing, offer: nil, counterpartyAddress: nil, walletAddress: walletAddress))
        let sold = walletOnchainGiftCounterparty(.buy, direction: .incoming, offer: nil, counterpartyAddress: "buyer wallet", walletAddress: walletAddress)
        XCTAssertEqual(sold?.title, "Buyer")
        XCTAssertEqual(sold?.address, "buyer wallet")

        let unknown = WalletOnchainGiftAction.offerDecline(.init(offerAddress: "escrow", counterpartyAddress: nil), price: nil, refundAmount: 10)
        let details = try XCTUnwrap(WalletOnchainGiftOfferDetails(unknown, giftOwner: nil, walletAddress: walletAddress))
        let declined = walletOnchainGiftCounterparty(unknown, direction: .incoming, offer: details, counterpartyAddress: nil, walletAddress: walletAddress)
        XCTAssertEqual(declined?.title, "Seller")
        XCTAssertNil(declined?.address)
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
