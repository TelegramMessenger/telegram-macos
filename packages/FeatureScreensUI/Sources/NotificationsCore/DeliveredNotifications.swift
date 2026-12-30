import Foundation
import PlatformServices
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
            return (account, .thread(thread, source, (userInfo["thread_data"] as? Data).flatMap { EngineCodableEntry(data: $0).get(MessageHistoryThreadData.self) }, necessary: true))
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

    public static func clear(_ peerId: EnginePeer.Id, threadId: Int64? = nil, maxId: EngineMessage.Id, accountId: AccountRecordId) {
        guard threadId == nil || maxId.namespace == Namespaces.Message.Cloud else { return }
        remove { notification in
            if notificationIsRead(notification.userInfo, in: peerId, threadId: threadId, upTo: maxId, accountId: accountId) { return true }
            guard threadId == nil, getNotificationMessageId(userInfo: notification.userInfo, for: "reply") != nil else { return false }
            return Int64(notification.userInfo["timestamp"] as? Int32 ?? 0) + 86_400 < Int64(Date().timeIntervalSince1970)
        }
    }

    static func clear(_ messageIds: [EngineMessage.Id], accountId: AccountRecordId) { remove { $0.userInfo["accountId"] as? Int64 == accountId.int64 && getNotificationMessageId(userInfo: $0.userInfo, for: "reply").map(messageIds.contains) ?? false } }

    static func clear(accountId: AccountRecordId) { remove { $0.userInfo["accountId"] as? Int64 == accountId.int64 } }

    static func clearRead(of account: Account) -> Disposable {
        let subscriptions = DisposableSet(), id = account.id, engine = TelegramEngine(account: account)
        let data = engine.data
        subscriptions.add(account.stateManager.appliedIncomingReadMessages.start(next: { clear($0, accountId: id) }))
        subscriptions.add(account.stateManager.deletedMessages.start(next: { _ in clearRead(engine) }))
        subscriptions.add(NotificationReadHooks.counts(engine).start(next: { _ in clearRead(engine) }))
        let reactions = DisposableDict<EngineMessage.Id>(), follow = { (messageId: EngineMessage.Id) -> Void in
            let seen = data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> filter { $0?._asMessage().reactionsAttribute?.hasUnseen != true } |> take(1)
            reactions.set(seen.start(next: { _ in clearRead(engine) }), forKey: messageId)
        }
        subscriptions.add(reactions)
        subscriptions.add(account.stateManager.reactionNotifications.start(next: { $0.map(\.message.id).forEach(follow) }))
        subscriptions.add(topicMarkers(engine).start(next: { if !$0.isEmpty { clearRead(engine) } }))
        queue.async { Platform.current.notifications.delivered { shown in
            let marked = shown.map(\.userInfo).filter { $0["accountId"] as? Int64 == id.int64 && $0["reaction"] != nil }
            marked.compactMap { getNotificationMessageId(userInfo: $0, for: "reply") }.forEach(follow)
        } }
        return subscriptions
    }

    static func topicMarkers(_ engine: TelegramEngine) -> Signal<[Int32?], NoError> {
        typealias Topic = TelegramEngine.EngineData.Item.Peer.ThreadData
        var topics = [String: Topic.Key]()
        return posted.signal() |> mapToQueue { identifier, info, removed -> Signal<(String, Topic.Key?), NoError> in
            guard case let .message(owner, message, _, _)? = NotificationOpening(info), owner == engine.account.id else { return .complete() }
            if removed { return .single((identifier, nil)) }
            return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: message)) |> map { stored in
                (identifier, stored?.threadId.map { Topic.Key(id: message.peerId, threadId: $0) })
            }
        } |> map { identifier, key in
            topics[identifier] = key
            return Set(topics.values)
        } |> distinctUntilChanged |> mapToSignal { keys -> Signal<[Int32?], NoError> in
            guard !keys.isEmpty else { return .single([]) }
            let items = keys.map { Topic(id: $0.id, threadId: $0.threadId) }
            return engine.data.subscribe(EngineDataList(items)) |> map { $0.map { $0?.maxIncomingReadId } } |> distinctUntilChanged
        }
    }

    private static func clearRead(_ engine: TelegramEngine) {
        queue.async { Platform.current.notifications.delivered { notifications in
            let read = NotificationReadHooks.delivered(engine) { readNotifications(notifications, accountId: engine.account.id, isRead: $0) }
            _ = read.start(next: { read in if !read.isEmpty { remove { shown in read.contains { $0.identifier == shown.identifier && $0.userInfo["reaction"] as? String == shown.userInfo["reaction"] as? String } } } })
        } }
    }

    public static func clear(peerIds: Set<EnginePeer.Id>, accountId: AccountRecordId) { if !peerIds.isEmpty { remove { notificationBelongs($0.userInfo, to: peerIds, accountId: accountId) } } }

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
