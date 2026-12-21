import XCTest
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
@testable import SettingsUI
final class SelectColorLoomScreensTests: XCTestCase {
    private let screenIds = [
        "settings.selectcolor", "settings.selectcolor.parent",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.selectColorMakeEmojisController)
        super.tearDown()
    }

    func testRegisterPopulatesSelectColorScreensWithBundledDocuments() throws {
        SelectColorLoomScreens.register()
        for id in screenIds {
            let entry = try bundledSettingsEntry(id)
            XCTAssertTrue(entry.requiresAccount, id)
            XCTAssertNotNil(entry.makeConfiguration, id)
        }
    }

    func testSelectColorParentRequiresAccount() {
        SelectColorLoomScreens.register()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("settings.selectcolor.parent", environment: environment, account: nil))
    }

    func testSelectColorAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Int64?, NSColor?, SelectColorEntertainmentInteractions, ChatLocation), LoomScreenHost?>.selectColorMakeEmojisController.name, "selectColor.makeEmojisController")
        AppActions.register(.selectColorMakeEmojisController) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.selectColorMakeEmojisController))
    }
}
