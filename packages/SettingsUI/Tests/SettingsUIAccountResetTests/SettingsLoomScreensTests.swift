import XCTest
import InputDataUI
@testable import SettingsUI

final class SettingsLoomScreensTests: XCTestCase {
    func testTwoStepResetsOnlyBeforePushingANewRoot() {
        UITestBootstrap.install()
        let navigation = LoomNavigationHost(LoomScreenHost(), nil)
        var events: [String] = []
        navigation.pushInterceptor = { _ in events.append("push"); return true }
        let present = settingsTwoStepPresenter(resetRoot: { _ in events.append("reset") }) { navigation }
        present(LoomScreenHost(), false, true)
        present(LoomScreenHost(), true, true)
        XCTAssertEqual(events, ["push", "reset", "push"])
    }
}
