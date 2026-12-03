import XCTest
import AppAnalytics
import InputDataUI
import LoomCore
import TelegramContext
@testable import LocationUI

final class LocationLoomScreensTests: XCTestCase {
    private let screenIds = [
        "location.livepreview",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.locationConfirmSend)
        super.tearDown()
    }

    func testRegisterPopulatesLocationScreensWithBundledDocuments() throws {
        LocationLoomScreens.register()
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

    func testLocationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(any LocationChatInteraction, AnalyticsContext, () -> Void), Void>.locationConfirmSend.name, "location.confirmSend")
        XCTAssertFalse(AppActions.isRegistered(.locationConfirmSend))
        AppActions.register(.locationConfirmSend) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.locationConfirmSend))
        AppActions.unregister(.locationConfirmSend)
        XCTAssertFalse(AppActions.isRegistered(.locationConfirmSend))
    }
}
