import XCTest
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
@testable import ChannelAdminUI

final class ChannelAdminAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.channelAdminPushPeerInfo)
        AppActions.unregister(.channelAdminParticipantModerationMenuItems)
        super.tearDown()
    }

    func testChannelAdminAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.channelAdminPushPeerInfo.name, "channelAdmin.pushPeerInfo")
        XCTAssertEqual(AppAction<(TelegramChannel, Peer, ChannelParticipant?), [ContextMenuItem]>.channelAdminParticipantModerationMenuItems.name, "channelAdmin.participantModerationMenuItems")
        AppActions.register(.channelAdminPushPeerInfo) { _, _ in }
        AppActions.register(.channelAdminParticipantModerationMenuItems) { _, _ in [] }
        XCTAssertTrue(AppActions.isRegistered(.channelAdminPushPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.channelAdminParticipantModerationMenuItems))
    }
}
