import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum NotificationOpening: Equatable {
    case assistant(account: Int64, conversation: Int32)
    case story(AccountRecordId, EnginePeer.Id)
    case message(AccountRecordId, EngineMessage.Id, source: EngineMessage.Id?, thread: EngineMessage.Id?)

    public init?(_ userInfo: [String: Any]) {
        guard let account = userInfo["accountId"] as? Int64 else { return nil }
        let accountId = AccountRecordId(rawValue: account)
        if let conversation = userInfo["ai.conversation"] as? Int {
            self = .assistant(account: account, conversation: Int32(conversation))
        } else if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 {
            self = .story(accountId, EnginePeer.Id(namespace: EnginePeer.Id.Namespace._internalFromInt32Value(namespace), id: EnginePeer.Id.Id._internalFromInt64Value(id)))
        } else if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
            let thread = userInfo["is_thread"] as? Bool == true ? getNotificationMessageId(userInfo: userInfo, for: "thread") : nil
            self = .message(accountId, messageId, source: getNotificationMessageId(userInfo: userInfo, for: "source"), thread: thread)
        } else { return nil }
    }

    public static func launch(_ userInfo: [String: Any]) -> (account: AccountRecordId, action: LaunchNavigation)? {
        switch NotificationOpening(userInfo) {
        case let .story(account, peerId)?: return (account, .story(peerId))
        case let .message(account, _, source, thread?)?:
            return (account, .thread(thread, source, (userInfo["thread_data"] as? Data).flatMap { CodableEntry(data: $0).get(MessageHistoryThreadData.self) }, necessary: true))
        case let .message(account, messageId, _, nil)?: return (account, .chat(messageId.peerId, necessary: true))
        case .assistant?, nil: return nil
        }
    }
}

public enum DeliveredNotifications {
    static let queue = Queue(name: "org.telegram.notifies")
    static let posted = ValuePipe<(String, [String: Any], Bool)>()
    private static let lockCount = Atomic(value: 0)
    static var locks: Int { lockCount.with { $0 } }

    public static func lock() { _ = lockCount.modify { $0 + 1 }; remove { $0.userInfo["accountId"] != nil } }

    public static func clear(_ peerId: EnginePeer.Id, maxId: EngineMessage.Id, accountId: AccountRecordId) {
        remove { notification in
            guard getNotificationMessageId(userInfo: notification.userInfo, for: "reply") != nil else { return false }
            let timestamp = notification.userInfo["timestamp"] as? Int32 ?? 0
            return notificationIsRead(notification.userInfo, in: peerId, upTo: maxId, accountId: accountId) || timestamp == 0 || timestamp + 24 * 60 * 60 < Int32(Date().timeIntervalSince1970)
        }
    }

    static func clear(_ messageIds: [EngineMessage.Id], accountId: AccountRecordId) {
        remove { $0.userInfo["accountId"] as? Int64 == accountId.int64 && getNotificationMessageId(userInfo: $0.userInfo, for: "reply").map(messageIds.contains) ?? false }
    }

    static func clear(accountId: AccountRecordId) { remove { $0.userInfo["accountId"] as? Int64 == accountId.int64 } }

    static func clearRead(of account: Account) -> Disposable {
        let subscriptions = DisposableSet(), id = account.id, postbox = account.postbox
        subscriptions.add(account.stateManager.appliedIncomingReadMessages.start(next: { clear($0, accountId: id) }))
        subscriptions.add(account.stateManager.deletedMessages.start(next: { _ in clearRead(accountId: id, postbox: postbox) }))
        subscriptions.add(postbox.combinedView(keys: [.unreadCounts(items: [.total(nil), .totalInGroup(Namespaces.PeerGroup.archive)])]).start(next: { _ in clearRead(accountId: id, postbox: postbox) }))
        let reactions = DisposableDict<EngineMessage.Id>(), follow = { (messageId: EngineMessage.Id) -> Void in
            let seen = TelegramEngine(account: account).data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> filter { $0?._asMessage().reactionsAttribute?.hasUnseen != true } |> take(1)
            reactions.set(seen.start(next: { _ in clearRead(accountId: id, postbox: postbox) }), forKey: messageId)
        }
        subscriptions.add(reactions)
        subscriptions.add(account.stateManager.reactionNotifications.start(next: { $0.map(\.message.id).forEach(follow) }))
        subscriptions.add(topicMarkers(id, postbox).start(next: { if !$0.isEmpty { clearRead(accountId: id, postbox: postbox) } }))
        queue.async { Platform.current.notifications.delivered { shown in
            let marked = shown.map(\.userInfo).filter { $0["accountId"] as? Int64 == id.int64 && $0["reaction"] != nil }
            marked.compactMap { getNotificationMessageId(userInfo: $0, for: "reply") }.forEach(follow)
        } }
        return subscriptions
    }

    static func topicMarkers(_ id: AccountRecordId, _ postbox: Postbox) -> Signal<[Int32?], NoError> {
        var topics = [String: PostboxViewKey]()
        return posted.signal() |> mapToQueue { identifier, info, removed -> Signal<(String, PostboxViewKey?), NoError> in
            guard case let .message(owner, message, _, _)? = NotificationOpening(info), owner == id else { return .complete() }
            if removed { return .single((identifier, nil)) }
            return postbox.transaction { transaction in
                (identifier, transaction.getMessage(message)?.threadId.map { .messageHistoryThreadInfo(peerId: message.peerId, threadId: $0) })
            }
        } |> map { identifier, key in
            topics[identifier] = key
            return Set(topics.values)
        } |> distinctUntilChanged |> mapToSignal { keys -> Signal<[Int32?], NoError> in
            guard !keys.isEmpty else { return .single([]) }
            return postbox.combinedView(keys: Array(keys)) |> map { view in
                keys.map { (view.views[$0] as? MessageHistoryThreadInfoView)?.info?.data.get(MessageHistoryThreadData.self)?.maxIncomingReadId }
            } |> distinctUntilChanged
        }
    }

    private static func clearRead(accountId: AccountRecordId, postbox: Postbox) {
        queue.async {
            Platform.current.notifications.delivered { notifications in
                let read = postbox.transaction { readNotifications(notifications, accountId: accountId, transaction: $0) }
                _ = read.start(next: { read in if !read.isEmpty { remove { shown in read.contains { $0.identifier == shown.identifier && $0.userInfo["reaction"] as? String == shown.userInfo["reaction"] as? String } } } })
            }
        }
    }

    public static func clear(peerIds: Set<EnginePeer.Id>, accountId: AccountRecordId) {
        if !peerIds.isEmpty { remove { notificationBelongs($0.userInfo, to: peerIds, accountId: accountId) } }
    }

    private static func remove(where matches: @escaping (PlatformDeliveredNotification) -> Bool) {
        let notifications = Platform.current.notifications
        queue.async { notifications.pending { waiting in notifications.delivered { shown in
            let removed = (waiting + shown).filter(matches), identifiers = removed.map(\.identifier)
            guard !identifiers.isEmpty else { return }
            removed.forEach { posted.putNext(($0.identifier, $0.userInfo, true)) }
            notifications.removePending(identifiers: identifiers)
            notifications.removeDelivered(identifiers: identifiers)
        } } }
    }
}
