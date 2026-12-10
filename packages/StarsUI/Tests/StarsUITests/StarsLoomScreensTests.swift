import AppKit
import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import TelegramContext
@testable import StarsUI

final class StarsLoomScreensTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    private let screenIds = [
        "stars.app_examples",
        "stars.gift_offer",
        "stars.fragment_price",
        "stars.onchain_offer",
        "stars.auction.list",
        "stars.nft_value",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.featureMakeStarReactionsModal)
        AppActions.unregister(.featureMakeGiftingModal)
        AppActions.unregister(.featureMakeStarPurchasePaidMediaModal)
        AppActions.unregister(.featureMakeStarPurchaseMessageModal)
        AppActions.unregister(.featureMakeStarTransactionModal)
        AppActions.unregister(.featureMakeStarAuctionBidModal)
        AppActions.unregister(.featureShowMultigift)
        AppActions.unregister(.featureShowStarsProlongSubscriptionTopup)
        super.tearDown()
    }

    func testRegisterPopulatesStarsScreensWithBundledDocuments() throws {
        StarsLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
        XCTAssertTrue(AppActions.isRegistered(.featureMakeStarReactionsModal))
        XCTAssertTrue(AppActions.isRegistered(.featureMakeGiftingModal))
        XCTAssertTrue(AppActions.isRegistered(.featureMakeStarPurchasePaidMediaModal))
        XCTAssertTrue(AppActions.isRegistered(.featureMakeStarPurchaseMessageModal))
        XCTAssertTrue(AppActions.isRegistered(.featureMakeStarTransactionModal))
        XCTAssertTrue(AppActions.isRegistered(.featureMakeStarAuctionBidModal))
        XCTAssertTrue(AppActions.isRegistered(.featureShowMultigift))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStarsProlongSubscriptionTopup))
    }
}
