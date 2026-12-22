import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import FeatureScreensUI
import LoomAppKit
import ApiCredentials
import AIAssistantUI
import ChatUI
import InputDataUI
import SettingsUI
import TelegramContext

final class UNUserNotifications : PlatformNotificationsDelegate {
    
    private let manager: SharedNotificationManager
    private let queue:Queue = Queue(name: "org.telegram.notifies")
    private init(manager: SharedNotificationManager) {
        self.manager = manager
        Platform.current.notifications.delegate = self
        registerCategories()
    }
    
    private var bindings: SharedNotificationBindings {
        return manager.bindings
    }
    
    func registerCategories() {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: L.notification.reply, buttonTitle: L.notification.titleReply, placeholder: L.notification.inputReply)
        Platform.current.notifications.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
    }
    private(set) static var current: UNUserNotifications?
    static func initialize(manager: SharedNotificationManager) {
        current = UNUserNotifications(manager: manager)
    }

    static func recurrentAuthorizationStatus(_ context: AccountContext) -> Signal<NotificationAuthorizationStatus, NoError> {
        return context.window.keyWindowUpdater |> mapToSignal { _ in
            return (authorizationStatus |> then(.complete() |> suspendAwareDelay(1 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
        } |> distinctUntilChanged
    }
    
    static var authorizationStatus: Signal<NotificationAuthorizationStatus, NoError> {
        return Signal { subscriber in
            Platform.current.notifications.authorizationStatus { status in
                let value: NotificationAuthorizationStatus?
                switch status {
                case .notDetermined:
                    value = .notDetermined
                case .denied:
                    value = .denied
                case .authorized:
                    value = .authorized
                case .provisional:
                    value = .provisional
                case .unsupported:
                    value = nil
                }
                if let value {
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                }
            }
            return EmptyDisposable
        }
    }
    
    private func focusWindow(_ accountId: AccountRecordId?) {
        appDelegate?.activeContext(for: accountId)?.window.makeKeyAndOrderFront(nil)
        Platform.current.application.activate(ignoringOtherApps: true)
    }

    private func activateNotification(userInfo:[String : Any], replyText: String? = nil) {
        if manager.deferUntilPasscodeUnlock({ [weak self] in self?.activateNotification(userInfo: userInfo, replyText: replyText) }) {
            focusWindow(nil)
            return
        }
        if let conversation = userInfo["ai.conversation"] as? Int, let accountId = userInfo["accountId"] as? Int64 {
            Platform.current.application.activate(ignoringOtherApps: true)
            _ = AIAssistantChats.activateNotification(account: accountId, conversation: Int32(conversation))
            return
        }
        if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32, let accountId = userInfo["accountId"] as? Int64 {
            let accountId = AccountRecordId(rawValue: accountId)
            guard manager.activeAccounts.accounts.contains(where: { $0.0 == accountId }) else { return }
            let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
            bindings.navigate(accountId, .story(peerId))
            return
        }
        if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply"), let accountId = userInfo["accountId"] as? Int64 {
            
            let accountId = AccountRecordId(rawValue: accountId)
            
            guard let account = manager.activeAccounts.accounts.first(where: {$0.0 == accountId})?.1 else {
                return
            }
            
            LoomModals.closeAll()
            
            let fromId = getNotificationMessageId(userInfo: userInfo, for: "source")
            if let text = replyText {
                let target = fromId ?? messageId
                let peerId = target.peerId
                let enqueue: (String) -> Void = { text in
                    _ = (account.postbox.transaction { transaction in
                        notificationReplyDestination(for: target, peer: transaction.getPeer(peerId), threadId: transaction.getMessage(target)?.threadId)
                    } |> mapToSignal { destination in
                        enqueueMessages(account: account, peerId: peerId, messages: [EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: destination.threadId, replyToMessageId: destination.replyTo, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
                    }).start()
                    ChatAgentHooks.shared.observe?(peerId, "", .messageSent(text: text))
                }
                if let rewrite = ChatAgentHooks.shared.transform?(peerId, .send, text) {
                    _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { enqueue($0) })
                } else {
                    enqueue(text)
                }
            } else {
                if userInfo["is_thread"] as? Bool == true, let threadId = getNotificationMessageId(userInfo: userInfo, for: "thread") {
                    let threadData = (userInfo["thread_data"] as? Data).flatMap { CodableEntry(data: $0).get(MessageHistoryThreadData.self) }
                    bindings.navigate(accountId, .thread(threadId, fromId, threadData, necessary: true))
                } else {
                    bindings.navigate(accountId, .chat(messageId.peerId, necessary: true))
                }
                focusWindow(accountId)
            }
        } else {
            focusWindow(nil)
        }
    }
    
    func add(_ notification: PlatformNotificationRequest) -> Void {
        guard let containerUrl = ApiEnvironment.legacyContainerURL?.path else {
            return
        }
        let post: (PlatformNotificationRequest) -> Void = { Platform.current.notifications.post($0, completion: nil) }
        guard let soundName = notification.soundName, soundName != PlatformNotificationRequest.defaultSoundName, Platform.current.notifications.isSupported else {
            post(notification)
            return
        }
        Platform.current.notifications.soundsEnabled { enabled in
            var notification = notification
            notification.soundName = nil
            if enabled, soundName.hasPrefix(containerUrl) {
                appDelegate?.playSound(soundName)
            } else if enabled {
                notification.soundName = soundName.nsstring.lastPathComponent.nsstring.deletingPathExtension
            }
            post(notification)
        }
    }

    func clearNotifies(_ peerId: PeerId, maxId: MessageId, accountId: AccountRecordId) {
        removeDelivered { notification in
            guard getNotificationMessageId(userInfo: notification.userInfo, for: "reply") != nil else {
                return false
            }
            let timestamp = notification.userInfo["timestamp"] as? Int32 ?? 0
            return notificationIsRead(notification.userInfo, in: peerId, upTo: maxId, accountId: accountId) || timestamp == 0 || timestamp + 24 * 60 * 60 < Int32(Date().timeIntervalSince1970)
        }
    }

    func clearNotifies(by msgIds: [MessageId]) {
        let msgIds = Set(msgIds)
        removeDelivered { notification in
            return getNotificationMessageId(userInfo: notification.userInfo, for: "reply").map(msgIds.contains) ?? false
        }
    }

    func clearReadNotifies(accountId: AccountRecordId, postbox: Postbox) {
        queue.async {
            Platform.current.notifications.delivered { notifications in
                _ = postbox.transaction { readNotificationIdentifiers(notifications, accountId: accountId, transaction: $0) }.start(next: { identifiers in
                    if !identifiers.isEmpty {
                        Platform.current.notifications.removeDelivered(identifiers: identifiers)
                    }
                })
            }
        }
    }

    func clearNotifies(peerIds: Set<PeerId>, accountId: AccountRecordId) {
        guard !peerIds.isEmpty else {
            return
        }
        let matches: (PlatformDeliveredNotification) -> Bool = { notificationBelongs($0.userInfo, to: peerIds, accountId: accountId) }
        removeDelivered(where: matches)
        queue.async {
            Platform.current.notifications.pending { requests in
                let identifiers = requests.filter(matches).map(\.identifier)
                if !identifiers.isEmpty {
                    Platform.current.notifications.removePending(identifiers: identifiers)
                }
            }
        }
    }

    private func removeDelivered(where matches: @escaping (PlatformDeliveredNotification) -> Bool) {
        queue.async {
            Platform.current.notifications.delivered { notifications in
                let identifiers = notifications.filter(matches).map(\.identifier)
                if !identifiers.isEmpty {
                    Platform.current.notifications.removeDelivered(identifiers: identifiers)
                }
            }
        }
    }

    func authorize(completion:@escaping(UNUserNotifications)->Void) {
        Platform.current.notifications.requestAuthorization { [weak self] granted in
            if granted, let self {
                completion(self)
            }
        }
    }

    func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) {
        let accountId = (notification.userInfo["accountId"] as? Int64).map(AccountRecordId.init(rawValue:))
        guard let window = appDelegate?.activeContext(for: accountId)?.window else {
            return
        }
        if manager.requestUserAttention && !window.isKeyWindow {
            Platform.current.application.requestUserAttention(.informational)
        }
    }

    func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        let userInfo = notification.userInfo
        switch response {
        case .opened:
            activateNotification(userInfo: userInfo)
            if manager.requestUserAttention {
                Platform.current.application.requestUserAttention(.informational)
            }
        case let .replied(text):
            activateNotification(userInfo: userInfo, replyText: text)
        case .dismissedWithButton:
            guard !manager._lockedValue.passcodeLock else {
                return
            }
            if let timestamp = userInfo["timestamp"] as? Int32, let _ = userInfo["accountId"] as? Int64, let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
                bindings.applyMaxReadIndexInteractively(MessageIndex(id: messageId, timestamp: timestamp))
            }
        }
    }
}
