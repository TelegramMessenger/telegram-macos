import XCTest
@testable import StarsRules

final class StarGiftOnchainOfferTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    func testRequestErrorsMatchTheWalletOfferFailureRoutes() {
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "WALLET_REQUIRED"), .walletSetup)
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "OFFER_ALREADY_ACTIVE"), .message(L.starGift.onchainOfferErrorAlreadyActive))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "OFFER_INTENT_CONFLICT"), .message(L.starGift.onchainOfferErrorInProgress))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "GIFT_NOT_MINTED"), .message(L.starGift.onchainOfferErrorNotMinted))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "GIFT_RESALE_ACTIVE"), .message(L.starGift.onchainOfferErrorOnSale))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "GIFT_NOT_OWNER"), .message(L.starGift.onchainOfferErrorNotOwner))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "PRICE_INVALID"), .message(L.starGift.onchainOfferErrorPrice))
    }

    func testPlatformFeeUsesGrossNanogramsWithoutOverflow() {
        XCTAssertEqual(starGiftOnchainPlatformFee(111_000_000_000, basisPoints: 200), 2_220_000_000)
        XCTAssertEqual(starGiftOnchainPlatformFee(4_123_456_789, basisPoints: 500), 206_172_839)
        XCTAssertEqual(starGiftOnchainPlatformFee(4_123_456_789, basisPoints: 237), 97_725_925)
        XCTAssertEqual(starGiftOnchainPlatformFee(Int64.max, basisPoints: 10_000), Int64.max)
        XCTAssertEqual(starGiftOnchainPlatformFee(111, basisPoints: -1), 0)
    }
}
