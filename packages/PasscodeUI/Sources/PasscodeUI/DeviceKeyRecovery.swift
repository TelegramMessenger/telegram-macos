import Cocoa
import BuildConfig
import SwiftSignalKit

final class DeviceKeyRecovery {
    private let now: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping () -> Void) -> Disposable
    private let observe: (@escaping () -> Void) -> Disposable
    private let log: (String) -> Void
    private let retryTimer = MetaDisposable()
    private let quietTimer = MetaDisposable()
    private let observation = MetaDisposable()
    private var startedAt: TimeInterval?
    private var retry: (() -> Void)?
    private var waiting: (() -> Void)?
    private var attempt = 0
    private var inFlight = false
    private var retryRequested = false
    private(set) var isWaiting = false
    private var generation = 0

    var isActive: Bool { startedAt != nil }

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, schedule: @escaping (TimeInterval, @escaping () -> Void) -> Disposable = DeviceKeyRecovery.schedule, observe: @escaping (@escaping () -> Void) -> Disposable = DeviceKeyRecovery.observe, log: @escaping (String) -> Void = { _ in }) {
        self.now = now
        self.schedule = schedule
        self.observe = observe
        self.log = log
    }

    @discardableResult
    func handle(_ status: AppEncryptionStatus, retry: @escaping () -> Void, waiting: @escaping () -> Void) -> Bool {
        inFlight = false
        guard status == .deviceKeyUnavailable else {
            cancel()
            return false
        }
        self.retry = retry
        self.waiting = waiting
        if startedAt == nil {
            startedAt = now()
            let generation = self.generation
            observation.set(observe { [weak self] in
                guard let self, self.generation == generation else { return }
                self.retryNow()
            })
            quietTimer.set(schedule(12) { [weak self] in
                guard let self, self.isActive else { return }
                self.isWaiting = true
                self.waiting?()
                if !self.inFlight { self.scheduleRetry() }
            })
        }
        if retryRequested {
            retryRequested = false
            retryNow()
        } else {
            scheduleRetry()
        }
        return true
    }

    func loggingOutcome(of operation: @escaping () -> AppEncryptionStatus) -> () -> AppEncryptionStatus {
        guard let startedAt else { return operation }
        return { [now, log, attempt] in
            let status = operation()
            let elapsed = String(format: "%.3f", now() - startedAt)
            log("retry \(attempt) encryption status \(status.rawValue), elapsed \(elapsed) s")
            if status == .ok || status == .wrongPasscode || status == .recoveryPending {
                log("recovered after \(elapsed) s, \(attempt) retries")
            }
            return status
        }
    }

    func retryNow() {
        guard isActive else { return }
        guard !inFlight else {
            retryRequested = true
            return
        }
        retryTimer.set(nil)
        inFlight = true
        attempt += 1
        retry?()
    }

    private func scheduleRetry() {
        let backoff: [TimeInterval] = [0.25, 0.5, 1, 2, 4]
        let delay = isWaiting ? 30 : backoff[min(attempt, backoff.count - 1)]
        retryTimer.set(schedule(delay) { [weak self] in self?.retryNow() })
    }

    func cancel() {
        generation += 1
        startedAt = nil
        retry = nil
        waiting = nil
        inFlight = false
        retryRequested = false
        isWaiting = false
        attempt = 0
        retryTimer.set(nil)
        quietTimer.set(nil)
        observation.set(nil)
    }

    private static func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) -> Disposable {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        return ActionDisposable { work.cancel() }
    }

    private static func observe(_ action: @escaping () -> Void) -> Disposable {
        return observe(workspace: NSWorkspace.shared.notificationCenter, distributed: DistributedNotificationCenter.default(), action: action)
    }

    static func observe(workspace: NotificationCenter, distributed: NotificationCenter, action: @escaping () -> Void) -> Disposable {
        let tokens = [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification].map { name in
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in action() }
        }
        let unlocked = distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in action() }
        return ActionDisposable {
            tokens.forEach { workspace.removeObserver($0) }
            distributed.removeObserver(unlocked)
        }
    }

    deinit {
        retryTimer.dispose()
        quietTimer.dispose()
        observation.dispose()
    }
}
