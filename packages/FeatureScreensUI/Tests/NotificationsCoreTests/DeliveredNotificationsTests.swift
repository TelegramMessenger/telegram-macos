@testable import NotificationRules
import PlatformServices
import TelegramContext
import TelegramCore
import XCTest
@testable import NotificationsCore

final class DeliveredNotificationsTests: XCTestCase {
    private let owner = AccountRecordId(rawValue: 1)
    private let account: [String: Any] = ["accountId": Int64(1)]
    private let chat = testPeerId(Namespaces.Peer.CloudUser, 1), other = testPeerId(Namespaces.Peer.CloudChannel, 2)

    private func id(_ peer: EnginePeer.Id, _ id: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: id) }

    private func info(_ ids: [String: EngineMessage.Id], _ extra: [String: Any] = [:]) -> [String: Any] {
        ids.reduce(into: extra) { setNotificationMessageId($1.value, for: $1.key, in: &$0) }
    }
    private var ids: [String: EngineMessage.Id] { ["reply": id(other, 5), "source": id(chat, 6), "thread": id(other, 4)] }
    private var story: [String: Any] { account.merging(["story.peer.id": chat.id._internalGetInt64Value(), "story.peer.namespace": chat.namespace._internalGetInt32Value()]) { $1 } }

    func testALaunchNavigationIsMadeFromTheMessageTheTopicOrTheStory() throws {
        XCTAssertEqual(NotificationOpening.launch(story)?.action, .story(chat))
        XCTAssertEqual(NotificationOpening.launch(info(["reply": id(other, 5)], account))?.action, .chat(other, necessary: true))
        XCTAssertEqual(NotificationOpening.launch(info(["reply": id(other, 5)], account))?.account, owner)
        let comments = try XCTUnwrap(NotificationOpening.launch(info(ids, account.merging(["is_thread": true]) { $1 })))
        XCTAssertEqual(comments.action, .thread(id(other, 4), id(chat, 6), nil, necessary: true))
        let topic = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: chat, info: .init(title: "Trips", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
        let withTopic = info(ids, account.merging(["is_thread": true, "thread_data": try XCTUnwrap(EngineCodableEntry(topic)?.data)]) { $1 })
        guard case let .thread(_, _, data?, _)? = NotificationOpening.launch(withTopic)?.action else { return XCTFail("the topic is lost") }
        XCTAssertEqual(data.info.title, "Trips")
        for refused in [[:], account, info(ids), ["accountId": Int64(1), "ai.conversation": 7]] as [[String: Any]] { XCTAssertNil(NotificationOpening.launch(refused)) }
    }

    func testOpeningPicksAssistantThenStoryThenMessage() {
        XCTAssertEqual(NotificationOpening(story), .story(owner, chat))
        XCTAssertEqual(NotificationOpening(story.merging(["ai.conversation": 7]) { $1 }), .assistant(account: 1, conversation: 7))
        XCTAssertEqual(NotificationOpening(info(["reply": id(other, 5)], story)), .story(owner, chat))
        XCTAssertEqual(NotificationOpening(info(["reply": id(other, 5)], account)), .message(owner, id(other, 5), source: nil, thread: nil))
        XCTAssertEqual(NotificationOpening(info(ids, account)), .message(owner, id(other, 5), source: id(chat, 6), thread: nil))
        XCTAssertEqual(NotificationOpening(info(ids, account.merging(["is_thread": true]) { $1 })), .message(owner, id(other, 5), source: id(chat, 6), thread: id(other, 4)))
        for refused in [[:], account, info(ids), ["ai.conversation": 7]] as [[String: Any]] { XCTAssertNil(NotificationOpening(refused)) }
    }

    func testClearingRemovesOnlyTheMatchingNotifications() {
        let center = RecordingNotifications(), previous = Platform.current
        Platform.install(Platform.headless(notifications: center))
        defer { Platform.install(previous) }
        let now = Int32(Date().timeIntervalSince1970)
        func item(_ name: String, _ peer: EnginePeer.Id, _ message: Int32, account: Int64 = 1, topic: Int32? = nil, at timestamp: Int32? = nil) -> PlatformNotificationRequest {
            let ids = ["reply": id(peer, message), "thread": topic.map { id(peer, $0) }].compactMapValues { $0 }
            return PlatformNotificationRequest(identifier: name, title: "", body: "", userInfo: info(ids, ["accountId": account, "timestamp": timestamp ?? now]))
        }
        center.posted = [item("read", chat, 4, topic: 2), item("unread", chat, 6, topic: 2), item("sibling", chat, 3, topic: 1), item("plain", chat, 5), item("other chat", other, 4), item("other account", chat, 4, account: 2, topic: 2),
                        item("old", other, 9, at: now - 90_000), item("undated", other, 9, at: 0), PlatformNotificationRequest(identifier: "no message", title: "", body: "", userInfo: ["accountId": Int64(1)]), PlatformNotificationRequest(identifier: "key", title: "Touch the key", body: "")]
        let steps: [(() -> Void, Set<String>)] = [
            ({ DeliveredNotifications.clear(self.chat, maxId: self.id(self.chat, 5), accountId: self.owner) }, ["read", "plain", "sibling", "old", "undated"]),
            ({ DeliveredNotifications.clear(self.chat, threadId: 2, maxId: self.id(self.chat, 5), accountId: self.owner) }, ["read"]),
            ({ DeliveredNotifications.clear(self.chat, threadId: 2, maxId: .init(peerId: self.chat, namespace: Namespaces.Message.Local, id: 5), accountId: self.owner) }, []),
            ({ DeliveredNotifications.clear([self.id(self.chat, 4), self.id(self.chat, 99)], accountId: self.owner) }, ["read"]),
            ({ DeliveredNotifications.clear(peerIds: [self.chat], accountId: self.owner) }, ["read", "plain", "unread", "sibling"]),
            ({ DeliveredNotifications.clear(peerIds: [], accountId: self.owner) }, []),
            ({ DeliveredNotifications.lock() }, Set(center.posted.map(\.identifier)).subtracting(["key"])),
        ]
        for (clear, expected) in steps {
            (center.removed, center.removedPending) = ([], [])
            clear()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            XCTAssertEqual([center.removed, center.removedPending], [expected, expected])
        }
    }
}
