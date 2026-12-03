import XCTest
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
@testable import ComposeUI

final class ComposeLoomScreensTests: XCTestCase {
    private let screenIds = [
        "compose.channel_intro",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.composeNavigateToChat)
        AppActions.unregister(.composeMakeChannelVisibilityController)
        AppActions.unregister(.composeMakeChatController)
        super.tearDown()
    }

    func testRegisterPopulatesComposeScreensWithBundledDocuments() throws {
        ComposeLoomScreens.register()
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
    }

    func testComposeAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation), Void>.composeNavigateToChat.name, "compose.navigateToChat")
        XCTAssertEqual(AppAction<(PeerId, Bool, Bool), (controller: ViewController, completion: Signal<PeerId?, NoError>)?>.composeMakeChannelVisibilityController.name, "compose.makeChannelVisibilityController")
        XCTAssertEqual(AppAction<PeerId, ViewController>.composeMakeChatController.name, "compose.makeChatController")
        AppActions.register(.composeNavigateToChat) { _, _ in }
        AppActions.register(.composeMakeChannelVisibilityController) { _, _ in nil }
        AppActions.register(.composeMakeChatController) { _, _ in ViewController() }
        XCTAssertTrue(AppActions.isRegistered(.composeNavigateToChat))
        XCTAssertTrue(AppActions.isRegistered(.composeMakeChannelVisibilityController))
        XCTAssertTrue(AppActions.isRegistered(.composeMakeChatController))
    }
}
