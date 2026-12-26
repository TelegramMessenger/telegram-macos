@testable import NotificationRules
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore
import XCTest
@testable import NotificationsCore

final class DeliveredNotificationsTests: XCTestCase {
    private let owner = AccountRecordId(rawValue: 1)
    private let chat = testPeerId(Namespaces.Peer.CloudUser, 1), other = testPeerId(Namespaces.Peer.CloudChannel, 2)

    private func id(_ peer: PeerId, _ id: Int32) -> MessageId { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id) }

    private func info(_ ids: [String: MessageId], _ extra: [String: Any] = [:]) -> [String: Any] {
        var info = extra
        ids.forEach { setNotificationMessageId($1, for: $0, in: &info) }
        return info
    }

    func testALaunchNavigationIsMadeFromTheMessageTheTopicOrTheStory() throws {
        let account: [String: Any] = ["accountId": Int64(1)], ids = ["reply": id(other, 5), "source": id(chat, 6), "thread": id(other, 4)]
        let story = account.merging(["story.peer.id": chat.id._internalGetInt64Value(), "story.peer.namespace": chat.namespace._internalGetInt32Value()]) { $1 }
        XCTAssertEqual(NotificationOpening.launch(story)?.action, .story(chat))
        XCTAssertEqual(NotificationOpening.launch(info(["reply": id(other, 5)], account))?.action, .chat(other, necessary: true))
        XCTAssertEqual(NotificationOpening.launch(info(["reply": id(other, 5)], account))?.account, owner)
        let comments = try XCTUnwrap(NotificationOpening.launch(info(ids, account.merging(["is_thread": true]) { $1 })))
        XCTAssertEqual(comments.action, .thread(id(other, 4), id(chat, 6), nil, necessary: true))
        let topic = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: chat, info: .init(title: "Trips", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
        let withTopic = info(ids, account.merging(["is_thread": true, "thread_data": try XCTUnwrap(CodableEntry(topic)?.data)]) { $1 })
        guard case let .thread(_, _, data?, _)? = NotificationOpening.launch(withTopic)?.action else { return XCTFail("the topic is lost") }
        XCTAssertEqual(data.info.title, "Trips")
        for refused in [[:], account, info(ids), ["accountId": Int64(1), "ai.conversation": 7]] as [[String: Any]] { XCTAssertNil(NotificationOpening.launch(refused)) }
    }

    func testOpeningPicksAssistantThenStoryThenMessage() {
        let story: [String: Any] = ["accountId": Int64(1), "story.peer.id": chat.id._internalGetInt64Value(), "story.peer.namespace": chat.namespace._internalGetInt32Value()]
        XCTAssertEqual(NotificationOpening(story), .story(owner, chat))
        XCTAssertEqual(NotificationOpening(story.merging(["ai.conversation": 7]) { $1 }), .assistant(account: 1, conversation: 7))
        XCTAssertEqual(NotificationOpening(info(["reply": id(other, 5)], story)), .story(owner, chat))
        let account: [String: Any] = ["accountId": Int64(1)]
        XCTAssertEqual(NotificationOpening(info(["reply": id(other, 5)], account)), .message(owner, id(other, 5), source: nil, thread: nil))
        let ids = ["reply": id(other, 5), "source": id(chat, 6), "thread": id(other, 4)]
        XCTAssertEqual(NotificationOpening(info(ids, account)), .message(owner, id(other, 5), source: id(chat, 6), thread: nil))
        XCTAssertEqual(NotificationOpening(info(ids, account.merging(["is_thread": true]) { $1 })), .message(owner, id(other, 5), source: id(chat, 6), thread: id(other, 4)))
        for refused in [[:], account, info(ids), ["ai.conversation": 7]] as [[String: Any]] { XCTAssertNil(NotificationOpening(refused)) }
    }

    func testClearingRemovesOnlyTheMatchingNotifications() {
        let center = NotificationCenterDouble(), previous = Platform.current
        Platform.install(Platform.headless(notifications: center))
        defer { Platform.install(previous) }
        let now = Int32(Date().timeIntervalSince1970)
        func item(_ name: String, _ peer: PeerId, _ message: Int32, account: Int64 = 1, at timestamp: Int32) -> PlatformDeliveredNotification {
            PlatformDeliveredNotification(identifier: name, userInfo: info(["reply": id(peer, message)], ["accountId": account, "timestamp": timestamp]))
        }
        center.items = [item("read", chat, 4, at: now), item("unread", chat, 6, at: now), item("other chat", other, 4, at: now), item("other account", chat, 4, account: 2, at: now),
                        item("old", other, 9, at: now - 90_000), item("undated", other, 9, at: 0), PlatformDeliveredNotification(identifier: "no message", userInfo: ["accountId": Int64(1)])]
        let steps: [(() -> Void, Set<String>, Set<String>)] = [
            ({ DeliveredNotifications.clear(self.chat, maxId: self.id(self.chat, 5), accountId: self.owner) }, ["read", "old", "undated"], []),
            ({ DeliveredNotifications.clear([self.id(self.chat, 4), self.id(self.chat, 99)], accountId: self.owner) }, ["read"], []),
            ({ DeliveredNotifications.clear(peerIds: [self.chat], accountId: self.owner) }, ["read", "unread"], ["read", "unread"]),
            ({ DeliveredNotifications.clear(peerIds: [], accountId: self.owner) }, [], []),
        ]
        for (clear, delivered, pending) in steps {
            center.removed = ([], [])
            clear()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            XCTAssertEqual(center.removed.delivered, delivered)
            XCTAssertEqual(center.removed.pending, pending)
        }
    }
}

private final class NotificationCenterDouble: PlatformNotifications {
    var items: [PlatformDeliveredNotification] = []
    var removed: (delivered: Set<String>, pending: Set<String>) = ([], [])
    let isSupported = true
    var delegate: PlatformNotificationsDelegate?
    func setCategories(_ categories: [PlatformNotificationCategory]) {}
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {}
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {}
    func soundsEnabled(_ completion: @escaping (Bool) -> Void) {}
    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {}
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { DispatchQueue.main.async { completion(self.items) } }
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { DispatchQueue.main.async { completion(self.items) } }
    func removeDelivered(identifiers: [String]) { removed.delivered.formUnion(identifiers) }
    func removePending(identifiers: [String]) { removed.pending.formUnion(identifiers) }
}
