import XCTest
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
@testable import AffiliateUI

final class AffiliateLoomScreensTests: XCTestCase {
    private let screenIds = [
        "affiliate.start",
        "affiliate.link",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.affiliateOpenPeerInfo)
        super.tearDown()
    }

    func testRegisterPopulatesAffiliateScreensWithBundledDocuments() throws {
        AffiliateLoomScreens.register()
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

    func testAffiliateAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<PeerId, Void>.affiliateOpenPeerInfo.name, "affiliate.openPeerInfo")
        XCTAssertFalse(AppActions.isRegistered(.affiliateOpenPeerInfo))
        AppActions.register(.affiliateOpenPeerInfo) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.affiliateOpenPeerInfo))
        AppActions.unregister(.affiliateOpenPeerInfo)
        XCTAssertFalse(AppActions.isRegistered(.affiliateOpenPeerInfo))
    }
}
