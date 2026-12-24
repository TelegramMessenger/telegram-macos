import XCTest
import InputDataUI
import LoomCore
import Postbox
import Foundation
import LoomUI
import PlatformServices; import Colors
import TelegramContext
import TelegramCore
@testable import PeerModerationUI

final class PeerModerationLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.peerModerationPushPeerInfo)
        super.tearDown()
    }

    func testPeerModerationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(LoomNavigationHost, PeerId), Void>.peerModerationPushPeerInfo.name, "peerModeration.pushPeerInfo")
        AppActions.register(.peerModerationPushPeerInfo) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.peerModerationPushPeerInfo))
        AppActions.unregister(.peerModerationPushPeerInfo)
        XCTAssertFalse(AppActions.isRegistered(.peerModerationPushPeerInfo))
    }
}
