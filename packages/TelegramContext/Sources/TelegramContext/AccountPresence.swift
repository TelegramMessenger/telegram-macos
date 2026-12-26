import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore

public final class AccountPresence {
    struct Device {
        let isInUse: () -> Bool, idleTime: () -> TimeInterval, changes: Signal<Void, NoError>
        let observe: (PlatformWorkspaceEvent, @escaping () -> Void) -> PlatformObservation

        static let current = Device(isInUse: {
            let application = Platform.current.application
            return application.isActive && application.isRunning && !application.isHidden && Platform.current.workspace.isScreenLocked != true
        }, idleTime: { Platform.current.input.idleTime }, changes: Signal { subscriber in
            let center = NotificationCenter.default, events: [PlatformApplicationEvent] = [.didBecomeActive, .didResignActive, .didHide]
            let observers = events.map { center.addObserver(forName: Platform.current.application.notification($0), object: nil, queue: nil) { _ in subscriber.putNext(()) } }
            let timer = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: { subscriber.putNext(()) }, queue: .mainQueue())
            timer.start()
            return ActionDisposable {
                observers.forEach(center.removeObserver)
                timer.invalidate()
            }
        }, observe: { Platform.current.workspace.observe($0, $1) })
    }

    private let device: Device, isLocked: () -> Bool
    private let state = Promise((isSleeping: false, isOnline: false))
    private let subscriptions = DisposableSet()
    private var sleeping: Set<PlatformWorkspaceEvent> = []
    private var observations: [PlatformObservation] = []

    init<Account>(_ accounts: Signal<[(account: Account, isPrimary: Bool)], NoError>, device: Device, isLocked: @escaping () -> Bool, isSupport: @escaping (Account) -> Bool,
                  keep: @escaping (Account, _ isConnected: Bool, _ isOnline: Bool) -> Void) {
        (self.device, self.isLocked) = (device, isLocked)
        subscriptions.add(combineLatest(queue: .mainQueue(), accounts, state.get()).start(next: { accounts, state in
            for (account, isPrimary) in accounts { keep(account, !state.isSleeping, state.isOnline && (isPrimary || isSupport(account))) }
        }))
        for (sleep, wake) in [(.willSleep, .didWake), (.screensDidSleep, .screensDidWake)] as [(PlatformWorkspaceEvent, PlatformWorkspaceEvent)] {
            observations.append(device.observe(sleep) { [weak self] in
                self?.sleeping.insert(sleep)
                self?.update()
            })
            observations.append(device.observe(wake) { [weak self] in
                self?.sleeping.remove(sleep)
                self?.update()
            })
        }
        subscriptions.add(device.changes.start(next: { [weak self] in self?.update() }))
    }

    public convenience init(_ accounts: OpenAccounts, isLocked: @escaping () -> Bool = { false }, isSupport: @escaping (AccountRecordId) -> Bool = { _ in false }) {
        self.init(accounts.states |> map { state in state.accounts.map { ($0.1, $0.1 === state.primary) } }, device: .current, isLocked: isLocked, isSupport: { isSupport($0.id) }) { account, isConnected, isOnline in
            account.shouldBeServiceTaskMaster.set(.single(isConnected ? .always : .never))
            account.shouldExplicitelyKeepWorkerConnections.set(.single(false))
            account.applicationInForeground.set(.single(isOnline))
            account.shouldKeepOnlinePresence.set(.single(isOnline))
            account.shouldKeepBackgroundDownloadConnections.set(.single(false))
        }
    }

    deinit {
        subscriptions.dispose()
        observations.forEach { $0.cancel() }
    }

    public func update() {
        let isOnline = sleeping.isEmpty && device.isInUse() && !isLocked() && device.idleTime() < 30
        state.set(.single((sleeping.contains(.willSleep), isOnline)))
    }
}
