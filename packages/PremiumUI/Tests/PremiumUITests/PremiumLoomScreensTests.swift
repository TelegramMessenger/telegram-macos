import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
@testable import PremiumUI

final class PremiumLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featureShowPremiumBoardingPrompt)
        AppActions.unregister(.featureShowPremiumBoardingPromptFromRegion)
        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowFileLimit)
        super.tearDown()
    }

    func testRegistersItsAppActions() {
        PremiumLoomScreens.register()
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumBoardingPrompt))
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumBoardingPromptFromRegion))
        XCTAssertTrue(AppActions.isRegistered(.featureFileSizeLimitExceed))
        XCTAssertTrue(AppActions.isRegistered(.featureShowFileLimit))
    }

    func testDoubleLimitSource() {
        XCTAssertEqual(PremiumLogEventsSource(loomName: "doubleLimits:dialog_filters").value, PremiumLogEventsSource.double_limits(.dialog_filters).value)
    }
}
