import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum NotificationOpening: Equatable {
    case assistant(account: Int64, conversation: Int32)
    case story(AccountRecordId, PeerId)
    case message(AccountRecordId, MessageId, source: MessageId?, thread: MessageId?)

    public init?(_ userInfo: [String: Any]) {
        guard let account = userInfo["accountId"] as? Int64 else { return nil }
        let accountId = AccountRecordId(rawValue: account)
        if let conversation = userInfo["ai.conversation"] as? Int {
            self = .assistant(account: account, conversation: Int32(conversation))
        } else if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 {
            self = .story(accountId, PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id)))
        } else if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
            let thread = userInfo["is_thread"] as? Bool == true ? getNotificationMessageId(userInfo: userInfo, for: "thread") : nil
            self = .message(accountId, messageId, source: getNotificationMessageId(userInfo: userInfo, for: "source"), thread: thread)
        } else {
            return nil
        }
    }

    public static func launch(_ userInfo: [String: Any]) -> (account: AccountRecordId, action: LaunchNavigation)? {
        switch NotificationOpening(userInfo) {
        case let .story(account, peerId)?:
            return (account, .story(peerId))
        case let .message(account, _, source, thread?)?:
            return (account, .thread(thread, source, (userInfo["thread_data"] as? Data).flatMap { CodableEntry(data: $0).get(MessageHistoryThreadData.self) }, necessary: true))
        case let .message(account, messageId, _, nil)?:
            return (account, .chat(messageId.peerId, necessary: true))
        case .assistant?, nil:
            return nil
        }
    }
}

public enum DeliveredNotifications {
    static let queue = Queue(name: "org.telegram.notifies")

    public static func clear(_ peerId: PeerId, maxId: MessageId, accountId: AccountRecordId) {
        remove { notification in
            guard getNotificationMessageId(userInfo: notification.userInfo, for: "reply") != nil else { return false }
            let timestamp = notification.userInfo["timestamp"] as? Int32 ?? 0
            return notificationIsRead(notification.userInfo, in: peerId, upTo: maxId, accountId: accountId) || timestamp == 0 || timestamp + 24 * 60 * 60 < Int32(Date().timeIntervalSince1970)
        }
    }

    static func clear(_ messageIds: [MessageId], accountId: AccountRecordId) {
        let messageIds = Set(messageIds)
        remove { $0.userInfo["accountId"] as? Int64 == accountId.int64 && getNotificationMessageId(userInfo: $0.userInfo, for: "reply").map(messageIds.contains) ?? false }
    }

    static func clear(accountId: AccountRecordId) {
        remove { $0.userInfo["accountId"] as? Int64 == accountId.int64 }
    }

    static func clearRead(of account: Account) -> Disposable {
        let subscriptions = DisposableSet(), id = account.id, postbox = account.postbox
        subscriptions.add(account.stateManager.appliedIncomingReadMessages.start(next: { clear($0, accountId: id) }))
        subscriptions.add(account.stateManager.deletedMessages.start(next: { _ in clearRead(accountId: id, postbox: postbox) }))
        subscriptions.add(postbox.combinedView(keys: [.unreadCounts(items: [.total(nil), .totalInGroup(Namespaces.PeerGroup.archive)])]).start(next: { _ in clearRead(accountId: id, postbox: postbox) }))
        return subscriptions
    }

    private static func clearRead(accountId: AccountRecordId, postbox: Postbox) {
        queue.async {
            Platform.current.notifications.delivered { notifications in
                _ = postbox.transaction { readNotificationIdentifiers(notifications, accountId: accountId, transaction: $0) }.start(next: removeDelivered)
            }
        }
    }

    public static func clear(peerIds: Set<PeerId>, accountId: AccountRecordId) {
        guard !peerIds.isEmpty else { return }
        let matches: (PlatformDeliveredNotification) -> Bool = { notificationBelongs($0.userInfo, to: peerIds, accountId: accountId) }
        remove(where: matches)
        queue.async {
            Platform.current.notifications.pending { requests in
                let identifiers = requests.filter(matches).map(\.identifier)
                if !identifiers.isEmpty { Platform.current.notifications.removePending(identifiers: identifiers) }
            }
        }
    }

    private static func remove(where matches: @escaping (PlatformDeliveredNotification) -> Bool) {
        queue.async { Platform.current.notifications.delivered { removeDelivered($0.filter(matches).map(\.identifier)) } }
    }

    private static func removeDelivered(_ identifiers: [String]) {
        if !identifiers.isEmpty { Platform.current.notifications.removeDelivered(identifiers: identifiers) }
    }
}
