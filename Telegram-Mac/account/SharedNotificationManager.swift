import Foundation
import AppWiring
import SwiftSignalKit
import TelegramCore
import TelegramContext
import PlatformServices
import LoomUI
import FeatureScreensUI
import LocalAgent
import InputDataUI

final class SharedNotificationBindings {
    let navigate: (AccountRecordId, LaunchNavigation) -> Void
    init(navigate: @escaping (AccountRecordId, LaunchNavigation) -> Void) {
        self.navigate = navigate
    }
}


final class SharedNotificationManager {
    private let lock: AppLock
    private var passcodeEnabled: Bool?
    private var appliedAgentAccess: LocalAgentAccessLock?
    private var agentLockPolicyObserver: NSObjectProtocol?
    private let notificationListener: NotificationListener
    private let subscriptions = DisposableSet()
    private(set) var requestUserAttention = false
    var activeAccounts: (primary: Account?, accounts: [(AccountRecordId, Account)]) { notificationListener.activeAccounts }
    let bindings: SharedNotificationBindings

    init(_ sharedContext: SharedAccountContext, bindings: SharedNotificationBindings, presence: AccountPresence) {
        let lock = sharedContext.lock, accountManager = sharedContext.accountManager
        (self.lock, self.bindings) = (lock, bindings)
        notificationListener = NotificationListener(accountManager: accountManager, screenLocked: lock.states |> map(\.isLocked),
            isKeyWindow: UNUserNotifications.isKeyWindow, deliver: { UNUserNotifications.current?.deliver($0) })

        UNUserNotifications.initialize(manager: self, lock: lock)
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
        }, hideContent: { hidden in appDelegate?.enumerateAccountContexts { setRootSplitHidden(hidden, in: $0.window) } }, erase: { eraseProfile(rootPath: rootPath) })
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

func setRootSplitHidden(_ hidden: Bool, in window: PlatformWindow) {
    let hosts = window.contentHost?.subhosts.lazy.compactMap { ($0 as? LoomHost)?.appKitView }
    hosts?.compactMap(LoomSplit.hosting).first?.isHidden = hidden
}
