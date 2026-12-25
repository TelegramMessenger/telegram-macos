import AppAnalytics
import AppWiring
import ChatCore
import ChatModeTypes
import InputDataUI
import LockdownDialogs
import Postbox
import TelegramContext
import TelegramCore
import XCTest

private final class OpenChat: ChatSession, LoomPageContent {
    let chatInteraction: ChatInteraction, chatLocation: ChatLocation, mode = ChatMode.history
    var openChat: any ChatInteractionProtocol { chatInteraction }

    init(_ peer: PeerId, _ context: WiredAccount) {
        chatLocation = .peer(peer)
        chatInteraction = ChatInteraction(chatLocation: .peer(peer), context: context)
    }

    func inheritAnalyticsContext(_ context: AnalyticsContext) {}
    func pageLoaded() {}
}

final class OpenChatWiringTests: WiringTestCase {
    func testLockdownDoesNotAskAgainForAChatThatIsOpen() throws {
        let context = try account(), open = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5)), other = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6))
        AppHooks.install { nil }
        XCTAssertFalse(LockdownChatNavigationHooks.isOpen(context, open))
        let page = try LoomScreenController(.source("Rect()"), environment: environment)
        page.pageSession = OpenChat(open, context)
        navigation.push(page, false)
        waitUntil("The chat is open") { navigation.stack.contains { $0 === page } }
        XCTAssertTrue(LockdownChatNavigationHooks.isOpen(context, open))
        XCTAssertFalse(LockdownChatNavigationHooks.isOpen(context, other))
    }
}
