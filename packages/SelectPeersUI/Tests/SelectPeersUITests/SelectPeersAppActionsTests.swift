import XCTest
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import SelectPeersUI

final class SelectPeersAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.selectPeersMakeCreateBotModalController)
        AppActions.unregister(.selectPeersCreateGroupDirectly)
        AppActions.unregister(.selectPeersMakeCreateChannelController)
        AppActions.unregister(.selectPeersNavigateToChat)
        super.tearDown()
    }

    func testSelectPeersAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(String, String, String?, (PeerId?) -> Void), ModalViewController?>.selectPeersMakeCreateBotModalController.name, "selectPeers.makeCreateBotModalController")
        XCTAssertEqual(AppAction<([PeerId], CreateGroupRequires, (PeerId) -> Void), Void>.selectPeersCreateGroupDirectly.name, "selectPeers.createGroupDirectly")
        XCTAssertEqual(AppAction<(CreateChannelRequires, (PeerId) -> Void), ViewController?>.selectPeersMakeCreateChannelController.name, "selectPeers.makeCreateChannelController")
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation), Void>.selectPeersNavigateToChat.name, "selectPeers.navigateToChat")
        AppActions.register(.selectPeersMakeCreateBotModalController) { _, _ in nil }
        AppActions.register(.selectPeersCreateGroupDirectly) { _, _ in }
        AppActions.register(.selectPeersMakeCreateChannelController) { _, _ in nil }
        AppActions.register(.selectPeersNavigateToChat) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.selectPeersMakeCreateBotModalController))
        XCTAssertTrue(AppActions.isRegistered(.selectPeersCreateGroupDirectly))
        XCTAssertTrue(AppActions.isRegistered(.selectPeersMakeCreateChannelController))
        XCTAssertTrue(AppActions.isRegistered(.selectPeersNavigateToChat))
    }
}
