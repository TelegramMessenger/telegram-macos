import XCTest
import InputDataUI
import LoomCore
import Postbox
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
@testable import PeerModerationUI

final class PeerModerationLoomScreensTests: XCTestCase {
    private let screenIds = [
        "peer.blocklist",
        "peer.members",
        "peer.permissions",
        "peer.restricted",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.peerModerationPushPeerInfo)
        super.tearDown()
    }

    func testRegisterPopulatesAllPeerModerationScreensWithBundledDocuments() throws {
        PeerModerationLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertNotNil(entry.source.bundledSource, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testPeerModerationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(LoomNavigationHost, PeerId), Void>.peerModerationPushPeerInfo.name, "peerModeration.pushPeerInfo")
        AppActions.register(.peerModerationPushPeerInfo) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.peerModerationPushPeerInfo))
        AppActions.unregister(.peerModerationPushPeerInfo)
        XCTAssertFalse(AppActions.isRegistered(.peerModerationPushPeerInfo))
    }
}
