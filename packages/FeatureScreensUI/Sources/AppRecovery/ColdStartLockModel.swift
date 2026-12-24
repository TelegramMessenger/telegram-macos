import Foundation
import SwiftSignalKit

package final class ColdStartLockModel {
    package enum Recovery: String {
        case opening, waiting, deviceKeyUnavailable, databaseUnavailable, deviceKeyMissing, deviceKeyMismatch, deviceKeyDamaged, damaged
        case notReady
    }

    package enum Event: String {
        case rejected = "lockRejected"
        case focus = "lockFocus"
        case cleared = "lockCleared"
        case unlocked = "lockUnlocked"
    }

    package static let failedAttemptHold: TimeInterval = 1.0
    package let coldStart: Bool, appearance = MetaDisposable()
    package private(set) var recovery: Recovery?, retry: (() -> Void)?
    package private(set) var isVerifying = false
    private var verifyingSince: TimeInterval = 0, transition = 0
    private let clock: () -> TimeInterval, schedule: (TimeInterval, @escaping () -> Void) -> Void
    package var logoutImpl: () -> Void = {}, quitImpl: () -> Void = {}
    package var retryImpl: (() -> Void)?
    package var touchIdImpl: () -> Void = {}
    package var onValue: (String) -> Void = { _ in }
    package var onChange: (() -> Void)?, onEvent: ((Event) -> Void)?
    package var isTouchIdVisible = false { didSet { publish() } }
    package init(coldStart: Bool = false, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, action in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action) }) {
        (self.coldStart, self.clock, self.schedule) = (coldStart, clock, schedule)
    }
    package var isShowingRecovery: Bool { recovery != nil }
    package func submit(_ value: String) {
        guard !isVerifying else { return }
        onValue(value)
    }
    package var hasRetryHandler: Bool { retry != nil || retryImpl != nil }
    package func runRetry() { (retry ?? retryImpl)?() }
    package func showRecovery(_ reason: Recovery, retry: (() -> Void)? = nil) {
        setVerifying(false)
        recovery = reason
        self.retry = retry
        publish()
    }

    package func hideRecovery() {
        guard recovery != nil else { return }
        (recovery, retry) = (nil, nil)
        publish()
        onEvent?(.cleared)
    }

    package func setVerifying(_ verifying: Bool) {
        guard verifying != isVerifying else { return }
        isVerifying = verifying
        if verifying { verifyingSince = clock() }
        transition &+= 1
        publish()
    }

    package func rejectPasscode() {
        guard isVerifying else {
            onEvent?(.rejected)
            return
        }
        let transition = self.transition
        let finish = { [weak self] in
            guard let self, self.transition == transition, self.isVerifying else { return }
            self.setVerifying(false)
            self.onEvent?(.rejected)
        }
        let remaining = max(0, verifyingSince + ColdStartLockModel.failedAttemptHold - clock())
        if remaining > 0 { schedule(remaining, finish) } else { finish() }
    }
    package func focusInput() { onEvent?(.focus) }
    package func unlock() { onEvent?(.unlocked) }
    private func publish() { onChange?() }
}
