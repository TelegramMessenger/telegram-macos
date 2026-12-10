import Cocoa
import IOKit
import SwiftSignalKit
import Postbox
import TelegramCore
import BuildConfig
import TGUIKit
import LoomUI
import ObjcUtils
import InAppSettings
import NotificationsCore
import PasscodeCore
import WalletContext
import FocusFilterCore
import LocalAgent
import GalleryUI
import InstantPageUI
import PasscodeUI
import TelegramUtils

private func screenLockState(session: [String: Any]?, consoleLock: () -> Bool?) -> Bool? {
    guard let session,
          let onConsole = session[kCGSessionOnConsoleKey] as? Bool,
          let loginDone = session[kCGSessionLoginDoneKey] as? Bool else { return nil }
    guard onConsole && loginDone else { return true }
    let sessionLock = session["CGSSessionScreenIsLocked"]
    if let value = sessionLock {
        guard let locked = value as? Bool else { return nil }
        if locked { return true }
    }
    return consoleLock() ?? (sessionLock as? Bool)
}

private func currentScreenLock() -> Bool? {
    screenLockState(session: CGSessionCopyCurrentDictionary() as? [String: Any]) {
        let root = IORegistryGetRootEntry(kIOMasterPortDefault)
        guard root != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "IOConsoleLocked" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }
}

struct LockNotificationsData: Equatable {
    let screenLock: Bool
    let passcodeLock: Bool

    init(screenLock: Bool = true, passcodeLock: Bool = false) {
        self.screenLock = screenLock
        self.passcodeLock = passcodeLock
    }

    func withUpdatedScreenLock(_ lock: Bool) -> LockNotificationsData {
        LockNotificationsData(screenLock: lock, passcodeLock: passcodeLock)
    }

    func withUpdatedPasscodeLock(_ lock: Bool) -> LockNotificationsData {
        LockNotificationsData(screenLock: screenLock, passcodeLock: lock)
    }

    var isLocked: Bool {
        screenLock || passcodeLock
    }
}

final class SharedNotificationBindings {
    let navigateToChat:(Account, PeerId) -> Void
    let navigateToThread:(Account, MessageId, MessageId?, MessageHistoryThreadData?) -> Void // threadId, fromId
    let navigateToStory:(Account, PeerId) -> Void
    let applyMaxReadIndexInteractively:(MessageIndex)->Void
    init(navigateToChat: @escaping(Account, PeerId) -> Void, navigateToThread: @escaping(Account, MessageId, MessageId?, MessageHistoryThreadData?) -> Void, navigateToStory: @escaping(Account, PeerId) -> Void, applyMaxReadIndexInteractively:@escaping(MessageIndex)->Void) {
        self.navigateToChat = navigateToChat
        self.navigateToThread = navigateToThread
        self.navigateToStory = navigateToStory
        self.applyMaxReadIndexInteractively = applyMaxReadIndexInteractively
    }
}


private struct PasscodeLockRequest {
    let id: UUID
    let shouldLock: Bool
}

final class SharedNotificationManager : NSObject, NSUserNotificationCenterDelegate {

    private let screenLocked: Promise<LockNotificationsData>
    private(set) var _lockedValue:LockNotificationsData = LockNotificationsData() {
        didSet {
            publishCatalogAccess()
            didUpdateLocked?(_lockedValue)
        }
    }
    
    var didUpdateLocked:((LockNotificationsData)->Void)? = nil
    
    private let _passlock = Promise<PasscodeLockRequest>()
    private var passcodeLockRequestId = UUID()
    private var isPasscodeLockRequestPending = false
    private var lastKnownScreenLock: Bool?
    private var screenLockRetry: DispatchWorkItem?
    private var activeCatalogAccounts = Set<Int64>()
    private var publishedCatalogAccounts: Set<Int64>?
    private var hasVerifiedUnlock: Bool
    private let catalogAccessUpdated: (Bool) -> Void

    private let passcodeLockDeferral = PasscodeLockDeferral()
    private var hasPasscodeState = false
    private var passcodeEnabled: Bool?
    private var agentScreenLocked = LocalAgentScreenLock.isCurrentSessionLocked
    private var appliedAgentAccess: LocalAgentAccessLock?
    private let passcodeEnabledDisposable = MetaDisposable()
    private var agentLockPolicyObserver: NSObjectProtocol?

    var passlocked: Signal<Bool, NoError> {
        return _passlock.get() |> map { $0.shouldLock }
    }

    private func publishCatalogAccess() {
        let currentCatalog = !activeCatalogAccounts.isEmpty && publishedCatalogAccounts == activeCatalogAccounts
        catalogAccessUpdated(currentCatalog && localWipeOutcome == nil && hasVerifiedUnlock && !isPasscodeLockRequestPending && !_lockedValue.isLocked)
    }

    
    private func updateCatalogAccounts(active: Set<Int64>) {
        activeCatalogAccounts = active
        publishCatalogAccess()
    }

    private func updateCatalogAccounts(published: Set<Int64>?) {
        publishedCatalogAccounts = published
        publishCatalogAccess()
    }

    private func updateLocked(_ f:(LockNotificationsData) -> LockNotificationsData) {
        let value = f(_lockedValue)
        if value.isLocked && !_lockedValue.isLocked {
            MediaBoxPlaintextLeaseStore.shared.purgeAll()
        }
        applyAgentAccess(agentAccess(for: value))
        _lockedValue = value
        if #available(macOS 10.15, *) {
            PasscodeSession.setApplicationAvailable(!_lockedValue.passcodeLock)
        }
        screenLocked.set(.single(_lockedValue))
        updatePasscodeDeferral()
    }

    private func updatePasscodeDeferral() {
        passcodeLockDeferral.updateLocked(localWipeOutcome != nil || !hasPasscodeState || isPasscodeLockRequestPending || _lockedValue.passcodeLock)
    }

    private func agentAccess(for value: LockNotificationsData) -> LocalAgentAccessLock {
        if localWipeOutcome != nil {
            return .locked
        }
        let enabled = hasPasscodeState && (!isPasscodeLockRequestPending || passcodeEnabled == false) ? passcodeEnabled : nil
        return LocalAgentLockPolicy.access(passcodeEnabled: enabled, screenLocked: agentScreenLocked, passcodeLocked: value.passcodeLock, locksWithScreen: LocalAgentLockPolicy.locksWithScreen)
    }

    private func applyAgentAccess(_ access: LocalAgentAccessLock) {
        let previous = appliedAgentAccess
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

    private func updateAgentAccess() {
        let access = agentAccess(for: _lockedValue)
        if access != appliedAgentAccess {
            applyAgentAccess(access)
        }
    }

    func deferUntilPasscodeUnlock(_ action: @escaping () -> Void) -> Bool {
        return passcodeLockDeferral.deferWhileLocked(action)
    }

    var isPasscodeLocked: Signal<Bool, NoError> {
        return screenLocked.get() |> map { $0.passcodeLock } |> distinctUntilChanged
    }
    
    private let notificationListener: NotificationListener
    private let inAppSettingsDisposable = MetaDisposable()
    private let lockTimeoutDisposable = MetaDisposable()
    private let automaticLockDisposable = MetaDisposable()
    private var resignTimestamp: Int32?
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    
    var activeAccounts: (primary: Account?, accounts: [(AccountRecordId, Account)]) {
        return notificationListener.activeAccounts
    }
    let bindings: SharedNotificationBindings
    
    private var lockers:[ModalViewController] = []
    private var localWipeOutcome: Signal<Bool, NoError>? {
        didSet {
            updateAgentAccess()
            publishCatalogAccess()
            updatePasscodeDeferral()
        }
    }
    
    init(activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>, accountManager: AccountManager<TelegramAccountManagerTypes>, bindings: SharedNotificationBindings, focusPolicySource: any FocusFilterPolicySource, initialUnlockVerified: Bool, publishedCatalogAccounts: Signal<Set<Int64>?, NoError>, catalogAccessUpdated: @escaping (Bool) -> Void) {
        let screenLocked = Promise(LockNotificationsData())
        self.screenLocked = screenLocked
        self.notificationListener = NotificationListener(accountManager: accountManager, screenLocked: screenLocked.get() |> map { $0.isLocked })
        self.accountManager = accountManager
        self.bindings = bindings
        self.hasVerifiedUnlock = initialUnlockVerified
        self.catalogAccessUpdated = catalogAccessUpdated

        super.init()
        catalogAccessUpdated(false)
        updatePasscodeDeferral()

        if #available(macOS 10.15, *) {
            PasscodeSession.setApplicationAvailable(true)
        }
        
        UNUserNotifications.initialize(manager: self, focusPolicySource: focusPolicySource)
        
        inAppSettingsDisposable.set((appNotificationSettings(accountManager: accountManager) |> deliverOnMainQueue).start(next: { [weak self] inAppSettings in
            self?.notificationListener.showNotificationsOutOfFocus = inAppSettings.showNotificationsOutOfFocus
            self?.requestUserAttention = inAppSettings.requestUserAttention
        }))

        UNUserNotifications.current?.authorize(completion: { value in
            
        })
        
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenIsLocked), name: NSNotification.Name(rawValue: "com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenMayHaveUnlocked), name: NSNotification.Name(rawValue: "com.apple.screenIsUnlocked"), object: nil)

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenIsLocked), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionDidBecomeActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)


        passcodeEnabledDisposable.set((accountManager.accessChallengeData() |> map { $0.data.isLockable } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] enabled in
            self?.passcodeEnabled = enabled
            self?.updateAgentAccess()
        }))
        agentLockPolicyObserver = NotificationCenter.default.addObserver(forName: LocalAgentLockPolicy.didChange, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateAgentAccess()
        })

        
        _ = (_passlock.get()
        |> deliverOnMainQueue
        |> filter { self.receivePasscodeLockRequest($0) && $0.shouldLock }
        |> mapToSignal { request in
            combineLatest(additionalSettings(accountManager: accountManager), activeAccounts)
            |> take(1)
            |> map { settings, accounts in (request, settings, !accounts.accounts.isEmpty) }
        } |> deliverOnMainQueue |> mapToSignal { request, settings, hasAccounts -> Signal<(PasscodeLockRequest, Bool), NoError> in
            guard self.isCurrentPasscodeLockRequest(request) else { return .complete() }
            let noWindow = (PasscodeLockRequest(id: request.id, shouldLock: false), false)
            guard hasAccounts else { return .single(noWindow) }
            closeInstantView()
            closeGalleryViewer(false)
            closePipVideo()

            var signals: [Signal<Bool, NoError>] = []
            var lockedWindows = Set<ObjectIdentifier>()
            let lockWindow: (Window) -> Void = { window in
                guard lockedWindows.insert(ObjectIdentifier(window)).inserted else { return }
                setRootSplitHidden(true, in: window)
                closeAllModals(window: window)
                let unlocked = ValuePromise<Bool>(false)
                guard let controller = PasscodeLockController(accountManager, useTouchId: settings.useTouchId, logoutImpl: {
                    self.logout()
                }, onUnlock: {
                    unlocked.set(true)
                }) else {
                    Logger.shared.log("PasscodeLock", "the lock screen could not be loaded")
                    signals.append(.single(false))
                    return
                }

                self.lockers.append(controller)
                showModal(with: controller, for: window, isOverlay: true)
                signals.append(unlocked.get())
            }
            let lock: (AccountContext) -> Void = { context in
                context.sharedContext.closeCallWindowModals()
                _ = context.sharedContext.getAudioPlayer()?.pause()
                lockWindow(context.window)
            }
            appDelegate?.enumerateExternalChatContexts(lock)
            appDelegate?.enumerateAccountContexts(lock)
            if let window = appDelegate?.window {
                lockWindow(window)
            }
            guard !signals.isEmpty else { return .single(noWindow) }
            let signal = combineLatest(signals) |> map { values in
                passcodeLockIsActive(unlockedByWindow: values, loggedOut: false)
            }
            return (.single(true) |> then(signal)) |> map { locked in
                (PasscodeLockRequest(id: request.id, shouldLock: locked), !locked)
            }
        } |> deliverOnMainQueue).start(next: { request, authenticated in
                guard self.isCurrentPasscodeLockRequest(request) else { return }
                let lock = request.shouldLock
                
                let updateVisibility: (AccountContext) -> Void = { context in
                    setRootSplitHidden(lock, in: context.window)
                }
                appDelegate?.enumerateAccountContexts(updateVisibility)
                appDelegate?.enumerateExternalChatContexts(updateVisibility)
                if let window = appDelegate?.window {
                    setRootSplitHidden(lock, in: window)
                }
                if !lock {
                    while !self.lockers.isEmpty {
                        self.lockers.removeLast().close()
                    }
                }
                
                self.completePasscodeLockRequest(request, authenticated: authenticated)
            })
        
        _ = (activeAccounts |> deliverOnMainQueue).start(next: { accounts in
            self.notificationListener.updateAccounts(accounts)
            self.updateCatalogAccounts(active: Set(accounts.accounts.map { $0.0.int64 }))
        })
        
        
        _ = (publishedCatalogAccounts |> deliverOnMainQueue).start(next: { [weak self] ids in
            self?.updateCatalogAccounts(published: ids)
        })

        let cachedLockTimeout = Atomic<Int32??>(value: nil)
        lockTimeoutDisposable.set(combineLatest(accountManager.accessChallengeData(), passcodeSettingsView(accountManager)).start(next: { challenge, settings in
            let _ = cachedLockTimeout.swap(.some(challenge.data.isLockable ? settings.timeout : nil))
        }))
        
        let idleTicks = Signal<Void, NoError>.single(Void()) |> delay(10, queue: Queue.concurrentDefaultQueue()) |> restart
        let ticks = Signal<Void, NoError>.single(Void()) |> then(idleTicks)
        automaticLockDisposable.set(passlockCheck(ticks, cachedLockTimeout: cachedLockTimeout).start(next: { [weak self] shouldLock in
            guard let self, let request = self.automaticPasscodeLockRequest(shouldLock) else { return }
            self._passlock.set(.single(request))
        }))
        refreshScreenLock()
    }

    private func passlockCheck(_ ticks: Signal<Void, NoError>, cachedLockTimeout: Atomic<Int32??>) -> Signal<Bool, NoError> {
        let accountManager = self.accountManager
        return ticks |> mapToSignal { () -> Signal<Int32?, NoError> in
            if let timeout = cachedLockTimeout.with({ $0 }) {
                return .single(timeout)
            }
            return accountManager.transaction { transaction -> Int32? in
                if transaction.getAccessChallengeData().isLockable {
                    return passcodeSettings(transaction).timeout
                } else {
                    return nil
                }
            }
        } |> deliverOnMainQueue |> map { [weak self] timeout -> Bool in
            guard let timeout else { return false }
            if let resignTimestamp = self?.resignTimestamp,
               Int32(Date().timeIntervalSince1970) - resignTimestamp > timeout {
                return true
            }
            return Int64(timeout) < SystemIdleTime()
        }
    }

    private func automaticPasscodeLockRequest(_ shouldLock: Bool) -> PasscodeLockRequest? {
        guard localWipeOutcome == nil, !isPasscodeLockRequestPending, !_lockedValue.passcodeLock else { return nil }
        if shouldLock {
            guard let id = beginPasscodeLockRequest() else { return nil }
            return PasscodeLockRequest(id: id, shouldLock: true)
        }
        return PasscodeLockRequest(id: passcodeLockRequestId, shouldLock: false)
    }

    private func beginPasscodeLockRequest() -> UUID? {
        guard !_lockedValue.passcodeLock, localWipeOutcome == nil else { return nil }
        let requestId = UUID()
        passcodeLockRequestId = requestId
        isPasscodeLockRequestPending = true
        updateAgentAccess()
        updatePasscodeDeferral()
        publishCatalogAccess()
        return requestId
    }

    private func isCurrentPasscodeLockRequest(_ request: PasscodeLockRequest) -> Bool {
        request.id == passcodeLockRequestId
    }

    private func receivePasscodeLockRequest(_ request: PasscodeLockRequest) -> Bool {
        guard isCurrentPasscodeLockRequest(request), !_lockedValue.passcodeLock else { return false }
        isPasscodeLockRequestPending = false
        hasPasscodeState = true
        if request.shouldLock {
            hasVerifiedUnlock = false
            updateLocked { $0.withUpdatedPasscodeLock(true) }
        } else {
            updateAgentAccess()
            publishCatalogAccess()
            updatePasscodeDeferral()
        }
        return true
    }

    private func completePasscodeLockRequest(_ request: PasscodeLockRequest, authenticated: Bool) {
        guard isCurrentPasscodeLockRequest(request) else { return }
        if !request.shouldLock {
            if authenticated {
                hasVerifiedUnlock = true
            } else {
                passcodeLockDeferral.discardPendingAction()
            }
        }
        updateLocked { $0.withUpdatedPasscodeLock(request.shouldLock) }
    }

    private func didCommitLocalWipe() {
        passcodeLockRequestId = UUID()
        isPasscodeLockRequestPending = false
        hasVerifiedUnlock = false
        passcodeLockDeferral.discardPendingAction()
        publishCatalogAccess()
    }

    func updatePasslock(_ signal: Signal<Bool, NoError>) {
        guard let requestId = beginPasscodeLockRequest() else { return }
        _passlock.set(signal |> map { PasscodeLockRequest(id: requestId, shouldLock: $0) })
    }

    func find(_ id: AccountRecordId?) -> AccountContext? {
        return appDelegate?.activeContext(for: id)
    }
    
    func logout() -> Signal<Bool, NoError> {
        if let localWipeOutcome = self.localWipeOutcome {
            return localWipeOutcome
        }
        guard let rootPath = appDelegate?.containerUrl else {
            return .single(false)
        }
        let accountManager = self.accountManager
        let ids = self.activeAccounts.accounts.map { $0.0 }
        let outcome = Promise<Bool>()
        let result = outcome.get() |> take(1)
        self.localWipeOutcome = result
        let committed: Signal<Bool, NoError> = Signal { subscriber in
            let lock = acquireLocalWipeLock(rootPath: rootPath)
            guard writeLocalWipeMarker(rootPath: rootPath) else {
                releaseLocalWipeLock(lock)
                Logger.shared.log("LocalWipe", "marker could not be written, logout aborted")
                subscriber.putNext(false)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let shredded = shredLocalDatabaseKey(rootPath: rootPath)
            if #available(macOS 10.15, *) {
                _ = try? resetWalletLocalSecrets()
            }
            Logger.shared.log("LocalWipe", "marker written, key shredded: \(shredded)")
            subscriber.putNext(true)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
        let recordsRemoved = accountManager.accountRecords()
        |> filter { view in
            return !view.records.contains(where: { ids.contains($0.id) })
        }
        |> take(1)
        |> ignoreValues
        let serverLogout = (combineLatest(ids.map { logoutFromAccount(id: $0, accountManager: accountManager, alreadyLoggedOutRemotely: false) }) |> ignoreValues |> then(recordsRemoved))
        |> timeout(5.0, queue: Queue.mainQueue(), alternate: .complete())
        _ = (committed |> deliverOnMainQueue).start(next: { [weak self] committed in
            guard committed else {
                self?.localWipeOutcome = nil
                outcome.set(.single(false))
                return
            }
            self?.didCommitLocalWipe()
            LocalAgentAccountLifecycle.accountsRemoved(nil)
            _ = (serverLogout |> deliverOnMainQueue).start(completed: {
                SharedNotificationManager.relaunchAfterLocalWipe()
            })
        })
        return result
    }

    static func relaunchAfterLocalWipe() {
        do {
            try appRelaunchProcess().run()
        } catch {
            Logger.shared.log("LocalWipe", "relaunch failed: \(error)")
        }
        NSApp.terminate(nil)
    }
    
    
    @objc public func windowDidBecomeKey() {
        self.resignTimestamp = nil
    }

    @objc public func windowDidResignKey() {
        self.resignTimestamp = Int32(Date().timeIntervalSince1970)
    }
    
    @objc private func screenIsLocked() {
        agentScreenLocked = true
        updateAgentAccess()
        applyScreenLock(true)
    }

    @objc private func screenMayHaveUnlocked() {
        agentScreenLocked = false
        updateAgentAccess()
        refreshScreenLock(expectingUnlock: true)
    }

    @objc private func sessionDidBecomeActive() {
        LocalAgentScreenLock.whenUnlocked { [weak self] in
            self?.screenMayHaveUnlocked()
        }
        refreshScreenLock(expectingUnlock: true)
    }

    private func refreshScreenLock(expectingUnlock: Bool = false) {
        applyScreenLock(currentScreenLock(), expectingUnlock: expectingUnlock)
    }

    private func applyScreenLock(_ locked: Bool?, expectingUnlock: Bool = false) {
        screenLockRetry?.cancel()
        screenLockRetry = nil
        if observeScreenLock(locked) && !_lockedValue.passcodeLock {
            updatePasslock(accountManager.transaction { $0.getAccessChallengeData().isLockable })
        }
        if locked == nil || (expectingUnlock && locked == true) {
            let retry = DispatchWorkItem { [weak self] in self?.refreshScreenLock(expectingUnlock: expectingUnlock) }
            screenLockRetry = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: retry)
        }
    }

    private func observeScreenLock(_ locked: Bool?) -> Bool {
        let requiresChallenge = locked == true && lastKnownScreenLock != true
        lastKnownScreenLock = locked
        let deny = locked ?? true
        if _lockedValue.screenLock != deny {
            updateLocked { $0.withUpdatedScreenLock(deny) }
        }
        _isLockedValue.set(deny)
        return requiresChallenge
    }

    private let _isLockedValue = ValuePromise(true, ignoreRepeated: true)
    var isLockedValue: Signal<Bool, NoError> {
        return _isLockedValue.get()
    }

    
    var isLocked: Bool {
        return _lockedValue.isLocked
    }
    
    private(set) var requestUserAttention: Bool = false
}

func setRootSplitHidden(_ hidden: Bool, in window: NSWindow) {
    for subview in window.contentView?.subviews ?? [] {
        if let container = subview as? ApplicationContainerView {
            container.setSplitHidden(hidden)
            break
        }
        if let subview = subview as? LoomSplitView {
            subview.isHidden = hidden
            break
        }
    }
}
