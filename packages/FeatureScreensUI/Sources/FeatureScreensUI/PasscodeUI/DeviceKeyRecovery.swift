import BuildConfig
import SwiftSignalKit
import PlatformServices

final class DeviceKeyRecovery {
    private let now: () -> TimeInterval, schedule: (TimeInterval, @escaping () -> Void) -> Disposable
    private let observe: (@escaping () -> Void) -> Disposable, log: (String) -> Void
    private let retryTimer = MetaDisposable(), quietTimer = MetaDisposable(), observation = MetaDisposable()
    private var startedAt: TimeInterval?, retry: (() -> Void)?, waiting: (() -> Void)?
    private var attempt = 0, inFlight = false, retryRequested = false
    private(set) var isWaiting = false
    private var generation = 0
    var isActive: Bool { startedAt != nil }
    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, schedule: @escaping (TimeInterval, @escaping () -> Void) -> Disposable = DeviceKeyRecovery.schedule, observe: @escaping (@escaping () -> Void) -> Disposable = DeviceKeyRecovery.observe, log: @escaping (String) -> Void = { _ in }) {
        (self.now, self.schedule) = (now, schedule)
        (self.observe, self.log) = (observe, log)
    }

    @discardableResult
    func handle(_ status: AppEncryptionStatus, retry: @escaping () -> Void, waiting: @escaping () -> Void) -> Bool {
        inFlight = false
        guard status == .deviceKeyUnavailable else {
            cancel()
            return false
        }
        (self.retry, self.waiting) = (retry, waiting)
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
        } else { scheduleRetry() }
        return true
    }

    func loggingOutcome(of operation: @escaping () -> AppEncryptionStatus) -> () -> AppEncryptionStatus {
        guard let startedAt else { return operation }
        return { [now, log, attempt] in
            let status = operation(), elapsed = String(format: "%.3f", now() - startedAt)
            log("retry \(attempt) encryption status \(status.rawValue), elapsed \(elapsed) s")
            if status == .ok || status == .wrongPasscode || status == .recoveryPending { log("recovered after \(elapsed) s, \(attempt) retries") }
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
        (startedAt, retry) = (nil, nil)
        waiting = nil
        inFlight = false
        (retryRequested, isWaiting) = (false, false)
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
        return observe(workspace: Platform.current.workspace.observe, distributed: DistributedNotificationCenter.default(), action: action)
    }
    static func observe(workspace: (PlatformWorkspaceEvent, @escaping () -> Void) -> PlatformObservation, distributed: NotificationCenter,
                        action: @escaping () -> Void) -> Disposable {
        let observations = [PlatformWorkspaceEvent.sessionDidBecomeActive, .screensDidWake, .didWake].map { workspace($0, action) }
        let unlocked = distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in action() }
        return ActionDisposable {
            observations.forEach { $0.cancel() }
            distributed.removeObserver(unlocked)
        }
    }
    deinit {
        retryTimer.dispose()
        quietTimer.dispose()
        observation.dispose()
    }
}
