import PlatformServices
import FocusFilterCore
import HiddenChats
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

final class UNUserNotifications {
    
    private let manager: SharedNotificationManager, lock: AppLock
    private var notifications: AppNotifications!
    private init(_ manager: SharedNotificationManager, _ lock: AppLock, _ focusPolicySource: any FocusFilterPolicySource) {
        (self.manager, self.lock) = (manager, lock)
        let resolver = FocusNotificationResolver(policySource: focusPolicySource, accounts: { manager.activeAccounts.accounts })
        var host = NotificationHost(account: { id in manager.activeAccounts.accounts.first { $0.0 == id }?.1 },
                                    isKeyWindow: { appDelegate?.activeContext(for: $0)?.window.isKeyWindow },
                                    requestsAttention: { manager.requestUserAttention },
                                    open: { [weak self] userInfo in self?.whenUnlocked { self?.open(userInfo) } })
        host.isLocked = { lock.state.isPasscodeLocked }
        host.whenUnlocked = { [weak self] in self?.whenUnlocked($0) }
        host.resolveDelivery = { accountId, peerId, done in
            resolver.resolve(identifier: .init(accountId: accountId.int64, peerId: peerId.toInt64())) { decision in
                guard decision.allowsNotification, let account = manager.activeAccounts.accounts.first(where: { $0.0 == accountId })?.1,
                      let visibility = HiddenChatsContext.context(for: account).currentIfLoaded, visibility.allowsActivity(from: peerId) else {
                    return done(nil)
                }
                let hidePreview = !lock.isResolved || lock.state.isLocked || visibility.hiddenPeerIds.contains(peerId)
                done(.init(filterCriteria: decision.filterCriteria, hidePreview: hidePreview))
            }
        }
        host.sound = { path in
            guard let container = ApiEnvironment.legacyContainerURL?.path, path.hasPrefix(container) else {
                return path.nsstring.lastPathComponent.nsstring.deletingPathExtension
            }
            appDelegate?.playSound(path)
            return nil
        }
        host.rewrite = { peerId, text in ChatAgentHooks.shared.transform?(peerId, .send, text) }
        host.sent = { peerId, text in ChatAgentHooks.shared.observe?(peerId, "", .messageSent(text: text)) }
        notifications = AppNotifications(host)
    }
    
    private var bindings: SharedNotificationBindings {
        return manager.bindings
    }
    
    func registerCategories() {
        notifications.registerCategories()
    }
    private(set) static var current: UNUserNotifications?
    static func initialize(manager: SharedNotificationManager, lock: AppLock, focusPolicySource: any FocusFilterPolicySource) {
        current = UNUserNotifications(manager, lock, focusPolicySource)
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

    private func whenUnlocked(_ action: @escaping () -> Void) {
        if lock.deferUntilUnlock({ [weak self] in self?.whenUnlocked(action) }) {
            focusWindow(nil)
        } else {
            action()
        }
    }

    private func open(_ userInfo: [String : Any]) {
        switch NotificationOpening(userInfo) {
        case let .assistant(accountId, conversation):
            Platform.current.application.activate(ignoringOtherApps: true)
            _ = AIAssistantChats.activateNotification(account: accountId, conversation: conversation)
        case .story, .message:
            guard let (accountId, action) = NotificationOpening.launch(userInfo), manager.activeAccounts.accounts.contains(where: { $0.0 == accountId }) else { return }
            LoomModals.closeAll()
            bindings.navigate(accountId, action)
            focusWindow(accountId)
        case nil:
            focusWindow(nil)
        }
    }

    func add(_ notification: PlatformNotificationRequest) -> Void {
        guard ApiEnvironment.legacyContainerURL != nil else { return }
        notifications.post(notification)
    }

    func authorize(completion:@escaping(UNUserNotifications)->Void) {
        notifications.authorize { [weak self] in self.map(completion) }
    }
}
