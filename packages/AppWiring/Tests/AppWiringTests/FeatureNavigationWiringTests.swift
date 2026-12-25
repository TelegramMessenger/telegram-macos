import AppWiring
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import XCTest

final class FeatureNavigationWiringTests: XCTestCase {
    func testAppHooksInstallsFeatureNavigationHooks() {
        let window = Hosts.current.documentWindow(name: "test", title: "", size: CGSize(width: 400, height: 300), minimum: CGSize(width: 200, height: 200))
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }))

        var placeholder = FeatureNavigationHooks()
        placeholder.isEmptyChatController = { _ in true }
        FeatureNavigationHooks.install(placeholder)
        XCTAssertTrue(FeatureNavigationHooks.shared.isEmptyChatController(LoomScreenHost()))

        AppHooks.install()
        XCTAssertFalse(FeatureNavigationHooks.shared.isEmptyChatController(LoomScreenHost()))
        XCTAssertFalse(FeatureNavigationHooks.shared.hasFeatureModal(.premiumBoarding, nil))
        XCTAssertFalse(FeatureNavigationHooks.shared.hasFeatureModal(.previewSender, nil))
        XCTAssertFalse(isEmptyChatScreen(LoomScreenHost()))
    }
}
