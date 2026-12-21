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
    private let screenIds = [
        "webapp.transferdata",
        "webapp.popup",
        "webapp.emojistatus_permission",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.featureOpenMainMiniApp)
        AppActions.unregister(.featureHasOpenMiniApps)
        AppActions.unregister(.featureBringMiniAppsToFront)
        super.tearDown()
    }

    func testRegisterPopulatesWebAppScreensWithBundledDocuments() throws {
        WebAppLoomScreens.register()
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
        XCTAssertTrue(AppActions.isRegistered(.featureOpenMainMiniApp))
        XCTAssertTrue(AppActions.isRegistered(.featureHasOpenMiniApps))
        XCTAssertTrue(AppActions.isRegistered(.featureBringMiniAppsToFront))
    }
}
