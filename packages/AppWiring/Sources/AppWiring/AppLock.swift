import AppAnalytics
import FeatureScreensUI
import Foundation
import GalleryUI
import HiddenChats
import InAppSettings
import InputDataUI
import LoomSignalBridge
import LoomUI
import PasscodeCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import WebAppUI

public final class AppLock {
    public struct Host {
        let windows: () -> [any AppAccountContext], hideContent: (Bool) -> Void, erase: () -> Bool
        public var willLock: () -> Void = {}
        public var willChange: (AppLockState) -> Void = { _ in }
        public var didChange: () -> Void = {}
        public var erased: () -> Void = {}

        public init(windows: @escaping () -> [any AppAccountContext], hideContent: @escaping (Bool) -> Void, erase: @escaping () -> Bool) {
            (self.windows, self.hideContent, self.erase) = (windows, hideContent, erase)
        }
    }

    public private(set) var state = AppLockState(), isResolved = false
    public var states: Signal<AppLockState, NoError> { changes.get() }
    public var refusesChanges: Bool { !isResolved || state.isLocked }

    private unowned let shared: AppShared
    private let changes = ValuePromise(AppLockState(), ignoreRepeated: true), idleLimit = Promise<Int32?>()
    private let trigger = PasscodeLockTrigger(), deferral = PasscodeLockDeferral(), subscriptions = DisposableSet()
    private var host: Host?, showBrowsers: () -> Void = {}, hasPasscode = false
    private var observations: [PlatformObservation] = [], screens: [ModalPresentable] = []
    private var absences: Set<PlatformWorkspaceEvent> = []
    private var erasing: Signal<Bool, NoError>?

    init(_ shared: AppShared) { self.shared = shared }

    deinit {
        subscriptions.dispose()
        observations.forEach { $0.cancel() }
    }

    public func start(_ host: Host) {
        self.host = host
        LoomToast.waitingScope = { [weak self] window in
            guard let context = self?.host?.windows().first(where: { $0.window === window }) else { return nil }
            let hidden = HiddenChatsContext.context(for: context.account)
            return hidden.isPrivate ? hidden : nil
        }
        if #available(macOS 10.15, *) { PasscodeSession.setApplicationAvailable(true) }
        let workspace = Platform.current.workspace, accountManager = shared.accountManager
        for (absence, end) in [(.screenDidLock, .screenDidUnlock), (.sessionDidResignActive, .sessionDidBecomeActive)] as [(PlatformWorkspaceEvent, PlatformWorkspaceEvent)] {
            observations.append(workspace.observe(absence) { [weak self] in self?.leave(absence) })
            observations.append(workspace.observe(end) { [weak self] in
                self?.comeBack(from: absence)
                self?.awaitUnlock()
            })
        }
        let keyed = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidBecomeKey), object: nil, queue: nil) { [weak self] in self?.installShortcut(in: $0.object) }
        observations.append(PlatformBlockObservation { NotificationCenter.default.removeObserver(keyed) })
        Platform.current.application.openWindows.forEach(installShortcut(in:))
        if workspace.isScreenLocked == true {
            absences = [.screenDidLock]
            update { $0.isScreenLocked = true }
        }
        let windows = trigger.signal |> mapToSignal { show in additionalSettings(accountManager: accountManager) |> take(1) |> map { (show, $0.useTouchId) } } |> deliverOnMainQueue |> filter { [weak self] show, _ in !show || self?.screens.isEmpty == true }
            |> mapToSignal { [weak self] show, useTouchId -> Signal<Bool, NoError> in
                guard let self else { return .never() }
                return show ? lockWindows(useTouchId: useTouchId) : isResolved ? .never() : .single(false)
            }
        subscriptions.add((windows |> deliverOnMainQueue).start(next: { [weak self] isLocked in
            guard let self else { return }
            host.hideContent(isLocked)
            if !isLocked {
                LoomModals.bringBack()
                let closing = screens
                screens = []
                closing.reversed().forEach { $0.close() }
                showBrowsers()
                showBrowsers = {}
            }
            isResolved = true
            update { $0.isPasscodeLocked = isLocked }
        }))
        subscriptions.add((accountManager.accessChallengeData() |> deliverOnMainQueue).start(next: { [weak self] in self?.hasPasscode = $0.data != .none }))
        idleLimit.set(combineLatest(accountManager.accessChallengeData(), passcodeSettingsView(accountManager)) |> map { $0.data.isLockable ? $1.timeout : nil })
        trigger.installIdleTrigger(Self.idleTrigger(timeout: idleLimit.get(), isLocked: changes.get() |> map(\.isPasscodeLocked), ticks: Self.ticks))
        trigger.trigger(idleLimit.get() |> take(1) |> deliverOnMainQueue |> map { $0.map { Int64($0) < Int64(Platform.current.input.idleTime) } ?? false })
    }

    private func leave(_ absence: PlatformWorkspaceEvent) {
        absences.insert(absence)
        lock()
        update { $0.isScreenLocked = true }
    }

    private func comeBack(from absence: PlatformWorkspaceEvent) {
        guard absences.remove(absence) != nil, absences.isEmpty else { return }
        update { $0.isScreenLocked = false }
    }

    private func awaitUnlock(attempts: Int = 30) {
        guard absences.contains(.screenDidLock) else { return }
        guard Platform.current.workspace.isScreenLocked == true else { return comeBack(from: .screenDidLock) }
        if attempts > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.awaitUnlock(attempts: attempts - 1) } }
    }

    static func ticks() -> Signal<Void, NoError> {
        Signal { subscriber in
            let timer = SwiftSignalKit.Timer(timeout: 10, repeat: true, completion: { subscriber.putNext(()) }, queue: .mainQueue())
            timer.start()
            let sleep = [PlatformWorkspaceEvent.willSleep, .didWake].map { event in
                Platform.current.workspace.observe(event) { subscriber.putNext(()) }
            }
            return ActionDisposable {
                timer.invalidate()
                sleep.forEach { $0.cancel() }
            }
        }
    }

    static func idleTrigger(timeout: Signal<Int32?, NoError>, isLocked: Signal<Bool, NoError>, ticks: @escaping () -> Signal<Void, NoError>,
                            now: @escaping () -> PasscodeAbsence.Moment = { (Platform.current.input.idleTime, PlatformClock.now, PlatformClock.nowWithSleep) }) -> Signal<Bool, NoError> {
        combineLatest(queue: .mainQueue(), timeout |> distinctUntilChanged, isLocked |> distinctUntilChanged)
            |> mapToSignal { timeout, locked -> Signal<Bool, NoError> in
                guard let timeout, !locked else { return .never() }
                var absence = PasscodeAbsence(now())
                return ticks() |> deliverOnMainQueue |> map { absence.isOver(timeout, at: now()) }
            }
    }

    func update(_ change: (inout AppLockState) -> Void) {
        var value = state
        change(&value)
        if value.isLocked, !state.isLocked { MediaBoxPlaintextLeaseStore.shared.purgeAll() }
        if value.isPasscodeLocked, !state.isPasscodeLocked { DeliveredNotifications.lock() }
        host?.willChange(value)
        state = value
        MediaPlaybackControlCenter.isLocked = value.isPasscodeLocked
        host?.didChange()
        if #available(macOS 10.15, *) { PasscodeSession.setApplicationAvailable(!value.isPasscodeLocked) }
        changes.set(value)
        deferral.updateLocked(value.isPasscodeLocked)
        LoomToast.isLocked = value.isPasscodeLocked
    }

    private func lockWindows(useTouchId: Bool) -> Signal<Bool, NoError> {
        host?.willLock()
        LoomMenuPresenter.closeAll()
        showBrowsers = BrowserStateContext.hideAll()
        closeGalleryViewer(false)
        closePipVideo()
        QuickLookPreview.current.hide()
        shared.closeCallWindowModals()
        let unlocks = (host?.windows() ?? []).map { context -> Signal<Bool, NoError> in
            LoomPopovers.closeAll(in: context.window)
            LoomModals.putAway(in: context.window)
            let unlocked = ValuePromise(false)
            let session = PasscodeLock(shared.accountManager, useTouchId: useTouchId, logoutImpl: { [weak self] in self?.logOutAndErase() ?? .single(false) })
            guard let environment = InputDataUIHooks.loomEnvironment(theme),
                  let screen = LoomScreens.modal("passcode.coldstart", environment: environment, native: ["lock": session], onResult: { if $0 == .bool(true) { unlocked.set(true) } }) else {
                Logger.shared.log("PasscodeLock", "the lock screen could not be loaded")
                return .single(false)
            }
            screens.append(screen)
            LoomScreens.present(screen, for: context.window, style: .overlay)
            Self.blockShortcuts(in: context.window, for: screen)
            return unlocked.get()
        }
        _ = shared.getAudioPlayer()?.pause()
        return .single(!unlocks.isEmpty) |> then(combineLatest(unlocks) |> map { passcodeLockIsActive(unlockedByWindow: $0, loggedOut: false) })
    }

    static func blockShortcuts(in window: HandlerWindow, for owner: AnyObject) {
        window.set(.All, nil, with: owner, priority: .supreme) { $0.modifiers.isDisjoint(with: [.command, .control, .option]) ? .rejected : .invokeNext }
    }

    public func isLockScreen(_ modal: ModalPresentable?) -> Bool { screens.contains { $0 === modal } }

    public func lock() { if !state.isPasscodeLocked { trigger.trigger(shared.accountManager.transaction { $0.getAccessChallengeData() != .none }) } }

    public func deferUntilUnlock(_ action: @escaping () -> Void) -> Bool { deferral.deferWhileLocked(action) }

    private func installShortcut(in keyed: Any?) {
        guard let window = keyed as? HandlerWindow else { return }
        window.remove(shortcut: "lock_passcode", object: self)
        window.set(shortcut: "lock_passcode", with: self, priority: .supreme) { [weak self, weak window] _ in
            guard let self, let contexts = host?.windows(), let context = contexts.first(where: { $0.window === window }) ?? contexts.first(where: { HiddenChatsContext.context(for: $0.account).isPrivate }) ?? contexts.last else { return .rejected }
            if HiddenChatsContext.context(for: context.account).isPrivate {
                HiddenChatsCoordinator.shared.leaveAll(animated: true)
                return .invoked
            }
            guard hasPasscode || context.window === window else { return .rejected }
            Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .lock))
            lock()
            if !hasPasscode { LoomScreens.open("settings.passcode_settings", context: context, presentation: .push) }
            return .invoked
        }
    }

    private func logOutAndErase() -> Signal<Bool, NoError> {
        if let erasing { return erasing }
        guard let host else { return .single(false) }
        let accountManager = shared.accountManager, outcome = Promise<Bool>(), result = outcome.get() |> take(1)
        erasing = result
        let erased = deferred { Signal<Bool, NoError>.single(host.erase()) } |> runOn(.concurrentDefaultQueue())
        _ = (combineLatest(erased, shared.activeAccounts |> take(1)) |> deliverOnMainQueue).start(next: { [weak self] erased, active in
            guard erased else {
                self?.erasing = nil
                outcome.set(.single(false))
                return
            }
            host.erased()
            self?.deferral.discardPendingAction()
            let ids = active.accounts.map { $0.0 }
            let removed = accountManager.accountRecords() |> filter { !$0.records.contains { ids.contains($0.id) } } |> take(1) |> ignoreValues
            let logout = combineLatest(ids.map { logoutFromAccount(id: $0, accountManager: accountManager, alreadyLoggedOutRemotely: false) }) |> ignoreValues |> then(removed)
            _ = (logout |> timeout(5, queue: .mainQueue(), alternate: .complete()) |> deliverOnMainQueue).start(completed: { Self.startOver() })
        })
        return result
    }

    public static func startOver() {
        let application = Platform.current.application
        do { try application.relaunchAfterExit() } catch { Logger.shared.log("LocalWipe", "relaunch failed: \(error)") }
        application.terminate()
    }
}
