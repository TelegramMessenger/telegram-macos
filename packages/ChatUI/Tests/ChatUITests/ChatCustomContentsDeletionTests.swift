import ChatModeTypes
import InputDataUI
import TelegramContext
import ChatCore
import LoomUI
import LoomCore
import TelegramCore
import Postbox
import UITestSupport
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testDeletingAMessageOfAQuickReplyOrWelcomeMessageAsksFirst() throws {
        let shared = try sharedCardAccount()
        let context = LoomMediaTestContext(account: shared.account, accountManager: shared.accountManager)
        let window = UITestBootstrap.window(size: CGSize(width: 600, height: 420), deferred: false)
        context.playbackWindow = window
        defer { window.close() }
        let provider = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = provider }
        var replies: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        let peer = makeChatTestUser(id: context.peerId, firstName: "Me")
        let id = MessageId(peerId: context.peerId, namespace: Namespaces.Message.Local, id: 7)
        for kind in [ChatCustomContentsKind.quickReplyMessageInput(shortcut: "hello"), .welcomeMessages] {
            let contents = AssistantContents(kind)
            let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context,
                                              native: ["location": ChatLocation.peer(context.peerId), "mode": ChatMode.customChatContents(contents: contents)])
            let controller = try XCTUnwrap(ChatController<LoomMediaTestContext>.binding(page as? LoomScreenController))
            controller.installDeletionActions()
            controller.chatInteraction.update { $0.updatingHeader { $0.peer = peer } }
            replies.removeAll()
            controller.chatInteraction.deleteMessages([id], nil)
            XCTAssertEqual(contents.deleted, [])
            XCTAssertEqual(replies.count, 1)
            replies.first?(LoomAsk.answer(button: "cancel", checked: false))
            XCTAssertEqual(contents.deleted, [])
            controller.chatInteraction.deleteMessages([id], nil)
            replies.last?(LoomAsk.answer(button: "ok", checked: false))
            XCTAssertEqual(contents.deleted, [id])
        }
    }
}
