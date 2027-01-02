import Foundation
import XCTest
import TelegramContext
@testable import StarsUI

final class StarsLoomScreensTests: EnglishTestCase {
    func testRegistersItsAppActions() {
        StarsLoomScreens.register()
        defer {
            AppActions.unregister(.featureShowMultigift)
        }
        XCTAssertTrue(AppActions.isRegistered(.featureShowMultigift))
    }
}
