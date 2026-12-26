import Foundation
import NotificationRules
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public struct NotificationDelivery {
    let filterCriteria: String?
    let hidePreview: Bool

    public init(filterCriteria: String? = nil, hidePreview: Bool = false) {
        self.filterCriteria = filterCriteria
        self.hidePreview = hidePreview
    }
}

public struct NotificationHost {
    let account: (AccountRecordId) -> Account?, isKeyWindow: (AccountRecordId?) -> Bool?
    let requestsAttention: () -> Bool, open: ([String: Any]) -> Void
    public var isLocked: () -> Bool = { false }
    public var whenUnlocked: (@escaping () -> Void) -> Void = { $0() }
    public var sound: (String) -> String? = { $0 }
    public var resolveDelivery: (AccountRecordId, PeerId, @escaping (NotificationDelivery?) -> Void) -> Void = { _, _, done in done(.init()) }
    public var rewrite: (PeerId, String) -> Signal<String, NoError>? = { _, _ in nil }
    public var sent: (PeerId, String) -> Void = { _, _ in }

    public init(account: @escaping (AccountRecordId) -> Account?, isKeyWindow: @escaping (AccountRecordId?) -> Bool?, requestsAttention: @escaping () -> Bool, open: @escaping ([String: Any]) -> Void) {
        (self.account, self.isKeyWindow, self.requestsAttention, self.open) = (account, isKeyWindow, requestsAttention, open)
    }

    func resolveDelivery(for userInfo: [String: Any], completion: @escaping (NotificationDelivery?) -> Void) {
        guard let accountId = userInfo["accountId"] as? Int64, let peerId = notificationPeerId(userInfo) else { return completion(.init()) }
        resolveDelivery(AccountRecordId(rawValue: accountId), peerId, completion)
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

    public func deliver(_ notification: PlatformNotificationRequest) {
        Platform.current.notifications.authorizationStatus { [weak self] status in
            switch status {
            case .authorized: self?.post(notification)
            case .notDetermined: self?.authorize { self?.post(notification) }
            default: break
            }
        }
    }

    public func authorize(_ granted: @escaping () -> Void) {
        Platform.current.notifications.requestAuthorization { if $0 { granted() } }
    }

    public func post(_ notification: PlatformNotificationRequest) {
        let notifications = Platform.current.notifications
        let sound = notification.soundName
        let custom = sound != nil && sound != PlatformNotificationRequest.defaultSoundName && notifications.isSupported
        let send: (Bool) -> Void = { [host] soundsEnabled in
            host.resolveDelivery(for: notification.userInfo) { delivery in
                guard let delivery, var request = hiddenChatNotification(notification, allowsActivity: true, hidden: delivery.hidePreview) else { return }
                request.filterCriteria = delivery.filterCriteria
                if delivery.hidePreview { request.userInfo["privatePreview"] = true }
                if custom, let sound { request.soundName = soundsEnabled ? host.sound(sound) : nil }
                notifications.post(request, completion: nil)
            }
        }
        if custom { notifications.soundsEnabled(send) } else { send(true) }
    }

    public func platformNotification(_ notification: PlatformDeliveredNotification, shouldPresent completion: @escaping (Bool) -> Void) {
        host.resolveDelivery(for: notification.userInfo) { delivery in
            guard let delivery else { return completion(false) }
            completion(!delivery.hidePreview || notification.userInfo["privatePreview"] as? Bool == true)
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
        case .dismissedWithButton:
            guard !host.isLocked(), let target = notificationReadTarget(userInfo), let account = host.account(target.accountId) else { return }
            _ = TelegramEngine(account: account).messages.applyMaxReadIndexInteractively(index: target.index).start()
        }
    }

    private func requestAttention() {
        if host.requestsAttention() { Platform.current.application.requestUserAttention(.informational) }
    }

    private func reply(_ text: String, to userInfo: [String: Any]) {
        guard case let .message(accountId, messageId, source, _)? = NotificationOpening(userInfo) else { return host.open(userInfo) }
        guard let account = host.account(accountId) else { return }
        let target = source ?? messageId, peerId = target.peerId
        let send: (String) -> Void = { [host] text in
            guard !host.isLocked() else { return }
            _ = (account.postbox.transaction { transaction in
                notificationReplyDestination(for: target, peer: transaction.getPeer(peerId), threadId: transaction.getMessage(target)?.threadId)
            } |> mapToSignal { destination in
                enqueueMessages(account: account, peerId: peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: destination.threadId, replyToMessageId: destination.replyTo, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
            }).start()
            host.sent(peerId, text)
        }
        if let rewritten = host.rewrite(peerId, text) {
            _ = (rewritten |> take(1) |> deliverOnMainQueue).start(next: send)
        } else {
            send(text)
        }
    }
}
