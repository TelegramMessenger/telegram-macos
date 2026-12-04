import XCTest
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
@testable import SelectColorUI

final class SelectColorLoomScreensTests: XCTestCase {
    private let screenIds = [
        "settings.selectcolor.parent",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.selectColorPremiumConfiguration)
        AppActions.unregister(.selectColorMakeEmojisController)
        AppActions.unregister(.selectColorMakeBoostInfoController)
        super.tearDown()
    }

    func testRegisterPopulatesSelectColorScreensWithBundledDocuments() throws {
        SelectColorLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertTrue(entry.requiresAccount, id)
            XCTAssertNotNil(entry.makeConfiguration, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testSelectColorParentRequiresAccount() {
        SelectColorLoomScreens.register()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("settings.selectcolor.parent", environment: environment, account: nil))
    }

    func testSelectColorAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, any SelectColorPremiumConfiguration>.selectColorPremiumConfiguration.name, "selectColor.premiumConfiguration")
        XCTAssertEqual(AppAction<(SelectColorEmojisMode, [SelectColorEmojiSelectedItem], NSColor?, SelectColorEntertainmentInteractions, ChatLocation), ViewController?>.selectColorMakeEmojisController.name, "selectColor.makeEmojisController")
        XCTAssertEqual(AppAction<(Peer, ChannelBoostStatus, MyBoostStatus?, SelectColorBoostSource), ModalViewController?>.selectColorMakeBoostInfoController.name, "selectColor.makeBoostInfoController")
        AppActions.register(.selectColorPremiumConfiguration) { _, _ in SelectColorPlaceholderPremiumConfiguration() }
        AppActions.register(.selectColorMakeEmojisController) { _, _ in nil }
        AppActions.register(.selectColorMakeBoostInfoController) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.selectColorPremiumConfiguration))
        XCTAssertTrue(AppActions.isRegistered(.selectColorMakeEmojisController))
        XCTAssertTrue(AppActions.isRegistered(.selectColorMakeBoostInfoController))
    }
}
