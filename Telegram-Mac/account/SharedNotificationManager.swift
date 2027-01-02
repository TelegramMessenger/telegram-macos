import Foundation
import AppWiring
import SwiftSignalKit
import TelegramCore
import TelegramContext
import PlatformServices
import FeatureScreensUI
import LocalAgent
import InputDataUI
import ApiCredentials
import AIAssistantUI
import ChatUI
import TelegramMedia

final class SharedNotificationManager {
    private(set) static var notifications: AppNotifications?
    private let lock: AppLock
    private var passcodeEnabled: Bool?
    private var appliedAgentAccess: LocalAgentAccessLock?
    private var agentLockPolicyObserver: NSObjectProtocol?
    private let notificationListener: NotificationListener
    private let subscriptions = DisposableSet()
    private var requestUserAttention = false

    init(_ sharedContext: SharedAccountContext, navigate: @escaping (AccountRecordId, LaunchNavigation) -> Void, presence: AccountPresence) {
        let lock = sharedContext.lock, accountManager = sharedContext.accountManager
        self.lock = lock
        let isKeyWindow = { (id: AccountRecordId?) in appDelegate?.activeContext(for: id)?.window.isKeyWindow }
        notificationListener = NotificationListener(accountManager: accountManager, screenLocked: lock.states |> map(\.isLocked),
            isKeyWindow: isKeyWindow, deliver: { request in
                guard let notifications = Self.notifications else { return }
                notifications.whenAuthorized { [weak notifications] in
                    guard ApiEnvironment.legacyContainerURL != nil else { return }
                    notifications?.post(request)
                }
            })
        var notificationHost = NotificationHost(account: { [notificationListener] id in notificationListener.activeAccounts.accounts.first { $0.0 == id }?.1 },
            isKeyWindow: isKeyWindow, requestsAttention: { self.requestUserAttention },
            open: { [weak self] in self?.open($0, navigate: navigate) })
        notificationHost.isLocked = { lock.refusesChanges }
        notificationHost.whenUnlocked = { [weak self] in self?.whenUnlocked($0) }
        notificationHost.sound = { path in
            guard let container = ApiEnvironment.legacyContainerURL?.path, path.hasPrefix(container) else {
                return path.nsstring.lastPathComponent.nsstring.deletingPathExtension
            }
            if let context = appDelegate?.currentApplicationContext?.context {
                SoundEffectPlay.play(engine: context.engine, path: path, volume: 0.7)
            }
            return nil
        }
        notificationHost.rewrite = { peerId, text in ChatAgentHooks.transform?(peerId, .send, text) }
        notificationHost.sent = { peerId, text in ChatAgentHooks.observe?(peerId, "", .messageSent(text: text)) }
        Self.notifications = AppNotifications(notificationHost)
        subscriptions.add((appNotificationSettings(accountManager: accountManager) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.notificationListener.showNotificationsOutOfFocus = $0.showNotificationsOutOfFocus
            self?.requestUserAttention = $0.requestUserAttention
        }))
        Platform.current.notifications.requestAuthorization { _ in }

        let rootPath = appDelegate?.containerUrl
        var host = AppLock.Host(windows: {
            var contexts: [any AppAccountContext] = appDelegate?.supportAccountContextValue?.chats.contexts ?? []
            appDelegate?.enumerateAccountContexts { contexts.append($0) }
            return contexts
        }, hideContent: { hidden in appDelegate?.enumerateApplicationContexts { $0.setContentHidden(hidden) } }, erase: { eraseProfile(rootPath: rootPath) })
        host.willLock = { LocalAgentPasscodeGate.shared.setLocked(true) }
        host.willChange = { [weak self] in self?.applyAgentAccess(for: $0) }
        host.didChange = { [weak presence] in presence?.update() }
        host.erased = { LocalAgentAccountLifecycle.accountsRemoved(nil) }
        lock.start(host)

        subscriptions.add((accountManager.accessChallengeData() |> map { $0.data.isLockable } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] in
            self?.passcodeEnabled = $0
            self?.updateAgentAccess()
        }))
        agentLockPolicyObserver = NotificationCenter.default.addObserver(forName: LocalAgentLockPolicy.didChange, object: nil, queue: .main) { [weak self] _ in self?.updateAgentAccess() }
        subscriptions.add((sharedContext.activeAccounts |> deliverOnMainQueue).start(next: { [weak self] in self?.notificationListener.updateAccounts(($0.primary, $0.accounts.map { ($0.0, $0.1) })) }))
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

    private func open(_ userInfo: [String: Any], navigate: @escaping (AccountRecordId, LaunchNavigation) -> Void) {
        switch NotificationOpening(userInfo) {
        case let .assistant(accountId, conversation):
            Platform.current.application.activate(ignoringOtherApps: true)
            _ = AIAssistantChats.activateNotification(account: accountId, conversation: conversation)
        case .story, .message:
            guard let (accountId, action) = NotificationOpening.launch(userInfo), notificationListener.activeAccounts.accounts.contains(where: { $0.0 == accountId }) else { return }
            focusWindow(accountId)
            LoomModals.closeAll { [weak self] in
                guard let self else { return }
                navigate(accountId, action)
                self.focusWindow(accountId)
            }
        case nil:
            focusWindow(nil)
        }
    }

    private func agentAccess(for state: AppLockState) -> LocalAgentAccessLock {
        LocalAgentLockPolicy.access(passcodeEnabled: lock.isResolved ? passcodeEnabled : nil, screenLocked: state.isScreenLocked, passcodeLocked: state.isPasscodeLocked, locksWithScreen: LocalAgentLockPolicy.locksWithScreen)
    }

    private func applyAgentAccess(for state: AppLockState) {
        let access = agentAccess(for: state), previous = appliedAgentAccess
        appliedAgentAccess = access
        switch access {
        case .pending:
            LocalAgentPasscodeGate.shared.setLocked(true)
        case .locked:
            LocalAgentPasscodeGate.shared.setLocked(true)
            AIAssistantHistory.flushAll()
            AIAssistantEncryptedStorage.setLocked(true)
        case .open:
            if previous != .open || AIAssistantEncryptedStorage.isLocked {
                AIAssistantEncryptedStorage.setLocked(false)
                AIAssistantHistory.flushAll()
            }
            LocalAgentPasscodeGate.shared.setLocked(false)
        }
    }

    private func updateAgentAccess() { if agentAccess(for: lock.state) != appliedAgentAccess { applyAgentAccess(for: lock.state) } }
}
