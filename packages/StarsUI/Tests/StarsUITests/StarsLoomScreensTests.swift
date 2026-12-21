import AppKit
import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
@testable import LoomUI
import TelegramContext
@testable import StarsUI

final class StarsLoomScreensTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    private let screenIds = [
        "stars.transaction", "stars.purchase", "stars.reaction", "stars.list",
        "stars.gift.nft", "stars.gift.sell", "stars.gift.add_message",
        "stars.promo", "stars.gifting", "stars.marketplace",
        "stars.auction.info",
        "stars.app_examples",
        "stars.gift_offer",
        "stars.fragment_price",
        "stars.onchain_offer",
        "stars.auction.list",
        "stars.nft_value",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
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
        XCTAssertEqual(LoomScreenRegistry.entry("stars.auction.list")?.requiresAccount, true)
        XCTAssertTrue(AppActions.isRegistered(.featureShowMultigift))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStarsProlongSubscriptionTopup))
    }

    func testGiftAddMessageRibbonUsesMarginAtTopRightOfCard() throws {
        StarsLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("stars.app_examples"))
        guard case let .bundled(_, bundle) = entry.source,
              let url = bundle.url(forResource: "stars.gift.add_message", withExtension: "loomb", subdirectory: "Loom") else {
            return XCTFail("stars.gift.add_message must be bundled")
        }
        let document = try Document(data: Data(contentsOf: url))
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 340, height: 300), trust: .app)
        view.updateNow()
        let card = try XCTUnwrap(view.elements(where: { $0.style.id == "previewCard" }).first)
        let ribbon = try XCTUnwrap(card.children.first { $0.style.id == "previewRibbon" })
        XCTAssertEqual(ribbon.frame.minX, 162, accuracy: 0.5)
        XCTAssertEqual(ribbon.frame.width, 58, accuracy: 0.5)
    }
}
