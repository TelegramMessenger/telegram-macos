import PlatformServices
import Foundation
import AppWiring
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import FeatureScreensUI
import ApiCredentials
import AIAssistantUI
import ChatUI
import InputDataUI

final class UNUserNotifications {
    
    private let manager: SharedNotificationManager, lock: AppLock
    private var notifications: AppNotifications!
    private init(_ manager: SharedNotificationManager, _ lock: AppLock) {
        (self.manager, self.lock) = (manager, lock)
        var host = NotificationHost(account: { id in manager.activeAccounts.accounts.first { $0.0 == id }?.1 },
                                    isKeyWindow: Self.isKeyWindow,
                                    requestsAttention: { manager.requestUserAttention },
                                    open: { [weak self] in self?.open($0) })
        host.isLocked = { lock.refusesChanges }
        host.whenUnlocked = { [weak self] in self?.whenUnlocked($0) }
        host.sound = { path in
            guard let container = ApiEnvironment.legacyContainerURL?.path, path.hasPrefix(container) else {
                return path.nsstring.lastPathComponent.nsstring.deletingPathExtension
            }
            if let context = appDelegate?.currentApplicationContext?.context {
                SoundEffectPlay.play(engine: context.engine, path: path, volume: 0.7)
            }
            return nil
        }
        host.rewrite = { peerId, text in ChatAgentHooks.transform?(peerId, .send, text) }
        host.sent = { peerId, text in ChatAgentHooks.observe?(peerId, "", .messageSent(text: text)) }
        notifications = AppNotifications(host)
    }
    
    func registerCategories() {
        notifications.registerCategories()
    }
    private(set) static var current: UNUserNotifications?
    static func initialize(manager: SharedNotificationManager, lock: AppLock) {
        current = UNUserNotifications(manager, lock)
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
            focusWindow(accountId)
            LoomModals.closeAll { [weak self] in
                self?.manager.bindings.navigate(accountId, action)
                self?.focusWindow(accountId)
            }
        case nil:
            focusWindow(nil)
        }
    }

    func add(_ notification: PlatformNotificationRequest) -> Void {
        guard ApiEnvironment.legacyContainerURL != nil else { return }
        notifications.post(notification)
    }

    static func isKeyWindow(_ id: AccountRecordId?) -> Bool? { appDelegate?.activeContext(for: id)?.window.isKeyWindow }

    func deliver(_ notification: PlatformNotificationRequest) {
        notifications.whenAuthorized { [weak self] in self?.add(notification) }
    }
}
