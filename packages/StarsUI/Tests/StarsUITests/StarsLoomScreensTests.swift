import Foundation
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

    override func tearDown() {
        AppActions.unregister(.featureShowMultigift)
        AppActions.unregister(.featureShowStarsProlongSubscriptionTopup)
        super.tearDown()
    }

    func testRegistersItsAppActions() {
        StarsLoomScreens.register()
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
