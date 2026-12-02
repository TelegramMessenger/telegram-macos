import XCTest
import InputDataUI
import LoomCore
import Postbox
import TGUIKit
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
        AppActions.unregister(.peerModerationMakePeerInfoController)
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
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.peerModerationPushPeerInfo.name, "peerModeration.pushPeerInfo")
        XCTAssertEqual(AppAction<Peer, ViewController>.peerModerationMakePeerInfoController.name, "peerModeration.makePeerInfoController")
        AppActions.register(.peerModerationPushPeerInfo) { _, _ in }
        AppActions.register(.peerModerationMakePeerInfoController) { _, _ in ViewController() }
        XCTAssertTrue(AppActions.isRegistered(.peerModerationPushPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.peerModerationMakePeerInfoController))
        AppActions.unregister(.peerModerationPushPeerInfo)
        AppActions.unregister(.peerModerationMakePeerInfoController)
        XCTAssertFalse(AppActions.isRegistered(.peerModerationPushPeerInfo))
        XCTAssertFalse(AppActions.isRegistered(.peerModerationMakePeerInfoController))
    }
}
