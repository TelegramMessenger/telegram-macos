import Foundation
import NotificationRules
import PlatformServices
import SwiftSignalKit
import TelegramCore

public enum NotificationReadHooks {
    public typealias Settings<T> = (GlobalNotificationSettingsSet, (EnginePeer.Id) -> TelegramPeerNotificationSettings?, (EnginePeer.Id) -> Bool, (EnginePeer.Id) -> EngineRawPeer?, (EnginePeer.Id, Int64) -> MessageHistoryThreadData?) -> T
    public static var reactions: (TelegramEngine, @escaping Settings<[NotificationSource]>) -> Signal<[NotificationSource], NoError> = { _, _ in .single([]) }
    public static var presentations: (TelegramEngine, @escaping Settings<[String: NotificationPresentation]>) -> Signal<[String: NotificationPresentation], NoError> = { _, _ in .single([:]) }
    public static var delivered: (TelegramEngine, @escaping ((EngineMessage.Id, Bool) -> Bool) -> [PlatformDeliveredNotification]) -> Signal<[PlatformDeliveredNotification], NoError> = { _, _ in .single([]) }
    public static var unread: (TelegramEngine, @escaping ((EngineMessage.Id, Bool) -> Bool) -> Set<String>) -> Signal<Set<String>, NoError> = { _, _ in .single([]) }
    public static var message: (TelegramEngine, EngineMessage.Id) -> Signal<(EngineMessage, Bool)?, NoError> = { _, _ in .single(nil) }
    public static var counts: (TelegramEngine) -> Signal<Void, NoError> = { _ in .complete() }
}

public struct NotificationHost {
    let account: (AccountRecordId) -> Account?, isKeyWindow: (AccountRecordId?) -> Bool?
    let requestsAttention: () -> Bool, open: ([String: Any]) -> Void
    public var isLocked: () -> Bool = { false }
    public var whenUnlocked: (@escaping () -> Void) -> Void = { $0() }
    public var sound: (String) -> String? = { $0 }
    public var rewrite: (EnginePeer.Id, String) -> Signal<String, NoError>? = { _, _ in nil }
    public var sent: (EnginePeer.Id, String) -> Void = { _, _ in }

    public init(account: @escaping (AccountRecordId) -> Account?, isKeyWindow: @escaping (AccountRecordId?) -> Bool?, requestsAttention: @escaping () -> Bool, open: @escaping ([String: Any]) -> Void) {
        (self.account, self.isKeyWindow, self.requestsAttention, self.open) = (account, isKeyWindow, requestsAttention, open)
    }
}

public final class AppNotifications: PlatformNotificationsDelegate {
    private let host: NotificationHost

    public init(_ host: NotificationHost) {
        self.host = host
        Platform.current.notifications.delegate = self
        registerCategories()
    }

    public func registerCategories() {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: L.notification.reply, buttonTitle: L.notification.titleReply, placeholder: L.notification.inputReply)
        Platform.current.notifications.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
    }

    public func deliver(_ notification: PlatformNotificationRequest) { whenAuthorized { [weak self] in self?.post(notification) } }

    public func whenAuthorized(_ deliver: @escaping () -> Void) {
        Platform.current.notifications.authorizationStatus { [weak self, locks = DeliveredNotifications.locks] status in
            guard self != nil, locks == DeliveredNotifications.locks else { return }
            switch status {
            case .authorized: deliver()
            case .notDetermined: Platform.current.notifications.requestAuthorization { if $0, locks == DeliveredNotifications.locks { deliver() } }
            default: break
            }
        }
    }

    public func post(_ notification: PlatformNotificationRequest) {
        let notifications = Platform.current.notifications
        func send(_ request: PlatformNotificationRequest) {
            DeliveredNotifications.posted.putNext((request.identifier, request.userInfo, false))
            notifications.post(request, completion: nil)
        }
        guard let sound = notification.soundName, sound != PlatformNotificationRequest.defaultSoundName, notifications.isSupported else {
            return send(notification)
        }
        notifications.soundsEnabled { [host, locks = DeliveredNotifications.locks] enabled in
            guard locks == DeliveredNotifications.locks else { return }
            var notification = notification
            notification.soundName = enabled ? host.sound(sound) : nil
            send(notification)
        }
    }

    public func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) {
        let accountId = (notification.userInfo["accountId"] as? Int64).map(AccountRecordId.init(rawValue:))
        if host.isKeyWindow(accountId) == false { requestAttention() }
    }

    public func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        let userInfo = notification.userInfo
        switch response {
        case .opened:
            host.whenUnlocked { [host] in host.open(userInfo) }
            requestAttention()
        case let .replied(text):
            guard !host.isLocked() else { return host.whenUnlocked {} }
            reply(text, to: userInfo)
        case .dismissedWithButton: if !host.isLocked() { markAsRead(userInfo) }
        }
    }

    private func markAsRead(_ userInfo: [String: Any]) {
        guard case let .message(accountId, id, _, _)? = NotificationOpening(userInfo), let account = host.account(accountId) else { return }
        let engine = TelegramEngine(account: account)
        let actions = NotificationReadHooks.message(engine, id) |> map { $0.map { ($0.0.index, notificationReads($0.0, isNewestInTopic: $0.1)) } }
        _ = (actions |> deliverOnMainQueue).start(next: { found in
            guard let (index, reads) = found else { return }
            for read in reads {
                switch read {
                case .chat: _ = engine.messages.applyMaxReadIndexInteractively(index: index).start()
                case let .wholeTopic(threadId): _ = engine.messages.markForumThreadAsRead(peerId: id.peerId, threadId: threadId).start()
                case let .topic(threadId):
                    let topic = ChatReplyThreadMessage(peerId: id.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
                    ReplyThreadHistoryContext(account: account, peerId: id.peerId, data: topic).applyMaxReadIndex(messageIndex: index)
                case .mention: account.viewTracker.updateMarkMentionsSeenForMessageIds(messageIds: [id])
                case .reaction: account.viewTracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: [id])
                }
            }
        })
    }

    private func requestAttention() { if host.requestsAttention() { Platform.current.application.requestUserAttention(.informational) } }

    private func reply(_ text: String, to userInfo: [String: Any]) {
        guard case let .message(accountId, messageId, source, _)? = NotificationOpening(userInfo) else { return host.open(userInfo) }
        guard let account = host.account(accountId) else { return }
        let target = source ?? messageId, peerId = target.peerId
        let send: (String) -> Void = { [host] text in
            guard !host.isLocked() else { return }
            _ = (TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId), TelegramEngine.EngineData.Item.Messages.Message(id: target)) |> mapToSignal { peer, message in
                let destination = notificationReplyDestination(for: target, peer: peer, threadId: message?.threadId)
                return enqueueMessages(account: account, peerId: peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: destination.threadId, replyToMessageId: destination.replyTo, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
            }).start()
            host.sent(peerId, text)
        }
        guard let rewritten = host.rewrite(peerId, text) else { return send(text) }
        _ = (rewritten |> take(1) |> deliverOnMainQueue).start(next: send)
    }
}
