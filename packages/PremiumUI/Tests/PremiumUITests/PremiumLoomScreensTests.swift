import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import TelegramContext
@testable import PremiumUI

final class PremiumLoomScreensTests: XCTestCase {
    private let screenIds = [
        "premium.lock",
        "premium.limit",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.featureShowPremiumBoardingPrompt)
        AppActions.unregister(.featureMakePremiumShowReadStatusModal)
        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowFileLimit)
        super.tearDown()
    }

    func testRegisterPopulatesPremiumScreensWithBundledDocuments() throws {
        PremiumLoomScreens.register()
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
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumBoardingPrompt))
        XCTAssertTrue(AppActions.isRegistered(.featureMakePremiumShowReadStatusModal))
        XCTAssertTrue(AppActions.isRegistered(.featureFileSizeLimitExceed))
        XCTAssertTrue(AppActions.isRegistered(.featureShowFileLimit))
    }
}
