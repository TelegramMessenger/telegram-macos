import XCTest
import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import WebAppUI

final class WebAppLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featureOpenMainMiniApp)
        AppActions.unregister(.featureHasOpenMiniApps)
        AppActions.unregister(.featureBringMiniAppsToFront)
        super.tearDown()
    }

    func testRegistersItsAppActions() {
        WebAppLoomScreens.register()
        XCTAssertTrue(AppActions.isRegistered(.featureOpenMainMiniApp))
        XCTAssertTrue(AppActions.isRegistered(.featureHasOpenMiniApps))
        XCTAssertTrue(AppActions.isRegistered(.featureBringMiniAppsToFront))
    }
}
