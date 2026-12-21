import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
@testable import PremiumUI

final class PremiumLoomScreensTests: XCTestCase {
    private let screenIds = [
        "premium.boarding",
        "premium.lock",
        "premium.privacy_upsell",
        "premium.limit",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.featureShowPremiumBoardingPrompt)
        AppActions.unregister(.featureShowPremiumBoardingPromptFromRegion)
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
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumBoardingPromptFromRegion))
        XCTAssertTrue(AppActions.isRegistered(.featureFileSizeLimitExceed))
        XCTAssertTrue(AppActions.isRegistered(.featureShowFileLimit))
    }

    func testDoubleLimitSource() {
        XCTAssertEqual(PremiumLogEventsSource(loomName: "doubleLimits:dialog_filters").value, PremiumLogEventsSource.double_limits(.dialog_filters).value)
    }
}
