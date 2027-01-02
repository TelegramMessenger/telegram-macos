import Foundation; import InputDataUI
import TelegramCore; import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testGroupMemberCanHideButCannotPinWithoutPinRights() throws {
        let context = try sharedCardAccount()
        let id = EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(19)), namespace: Namespaces.Message.Cloud, id: 7)
        let group = makeChatTestGroup(id: id.peerId, title: "Group", participantCount: 3, defaultBannedRights: .init(flags: .banPinMessages, untilDate: .max))
        let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(group.id.toInt64()))])
        let controller = try XCTUnwrap(ChatController<MediaModeTestContext>.binding(page as? LoomScreenController))
        controller.installPinnedActions()
        controller.chatInteraction.update { $0.updatingHeader { $0.peer = group } }
        controller.chatInteraction.updatePinned(id, false, false, false)
        XCTAssertTrue(controller.chatInteraction.presentation.interfaceState.dismissedPinnedMessageId.isEmpty)
        controller.chatInteraction.updatePinned(id, true, false, false)
        XCTAssertEqual(controller.chatInteraction.presentation.interfaceState.dismissedPinnedMessageId, [id])
    }

    func testAClosedHistoryHostFreesItsList() throws { weak var freed: AnyObject?; try autoreleasepool { freed = try UITestBootstrap.historyHost(try sharedCardAccount(), in: UITestBootstrap.window(), size: CGSize(width: 320, height: 480)).host.surfaceView }; RunLoop.main.run(until: Date().addingTimeInterval(0.5)); XCTAssertNil(freed) }
    func testAChatControllerReleasedBeforeItsViewLoadsDeallocatesWithoutLoadingTheView() throws {
        let context = try sharedCardAccount()
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        weak var released: ChatController<MediaModeTestContext>?
        autoreleasepool {
            let controller = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController
            released = ChatController<MediaModeTestContext>.binding(controller)
            XCTAssertNotNil(released)
            XCTAssertFalse(controller.isLoaded())
        }
        let deadline = Date().addingTimeInterval(3)
        while released != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(released)
    }
}
