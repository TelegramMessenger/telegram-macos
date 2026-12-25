import PlatformServices
import Foundation
import AppWiring
import SwiftSignalKit
import TelegramCore
import Postbox
import FeatureScreensUI
import ApiCredentials
import AIAssistantUI
import ChatUI
import InputDataUI
import SettingsUI

final class UNUserNotifications : PlatformNotificationsDelegate {
    
    private let manager: SharedNotificationManager, lock: AppLock
    private init(_ manager: SharedNotificationManager, _ lock: AppLock) {
        (self.manager, self.lock) = (manager, lock)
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
    static func initialize(manager: SharedNotificationManager, lock: AppLock) {
        current = UNUserNotifications(manager, lock)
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
        if lock.deferUntilUnlock({ [weak self] in self?.activateNotification(userInfo: userInfo, replyText: replyText) }) {
            focusWindow(nil)
            return
        }
        switch NotificationOpening(userInfo) {
        case let .assistant(accountId, conversation):
            Platform.current.application.activate(ignoringOtherApps: true)
            _ = AIAssistantChats.activateNotification(account: accountId, conversation: conversation)
        case let .story(accountId, peerId):
            guard manager.activeAccounts.accounts.contains(where: { $0.0 == accountId }) else { return }
            bindings.navigate(accountId, .story(peerId))
        case let .message(accountId, messageId, source, threadId):
            guard let account = manager.activeAccounts.accounts.first(where: { $0.0 == accountId })?.1 else { return }
            if let replyText {
                reply(replyText, to: source ?? messageId, account: account)
                return
            }
            LoomModals.closeAll()
            if let threadId {
                let threadData = (userInfo["thread_data"] as? Data).flatMap { CodableEntry(data: $0).get(MessageHistoryThreadData.self) }
                bindings.navigate(accountId, .thread(threadId, source, threadData, necessary: true))
            } else {
                bindings.navigate(accountId, .chat(messageId.peerId, necessary: true))
            }
            focusWindow(accountId)
        case nil:
            focusWindow(nil)
        }
    }

    private func reply(_ text: String, to target: MessageId, account: Account) {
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
            guard !lock.state.isPasscodeLocked else {
                return
            }
            if let target = notificationReadTarget(userInfo), let account = manager.activeAccounts.accounts.first(where: { $0.0 == target.accountId })?.1 {
                _ = TelegramEngine(account: account).messages.applyMaxReadIndexInteractively(index: target.index).start()
            }
        }
    }
}
