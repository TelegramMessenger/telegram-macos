import Foundation
import SwiftSignalKit

final class ColdStartLockModel {
    enum Recovery: String {
        case opening, waiting, deviceKeyUnavailable, databaseUnavailable, deviceKeyMissing, deviceKeyMismatch, deviceKeyDamaged, damaged
        case notReady
    }

    enum Event: String {
        case rejected = "lockRejected"
        case focus = "lockFocus"
        case cleared = "lockCleared"
        case unlocked = "lockUnlocked"
    }

    static let failedAttemptHold: CFTimeInterval = 1.0
    let coldStart: Bool, appearance = MetaDisposable()
    private(set) var recovery: Recovery?, retry: (() -> Void)?
    private(set) var isVerifying = false
    private var verifyingSince: CFTimeInterval = 0, transition = 0
    private let clock: () -> CFTimeInterval, schedule: (CFTimeInterval, @escaping () -> Void) -> Void
    var logoutImpl: () -> Void = {}, quitImpl: () -> Void = {}
    var retryImpl: (() -> Void)?
    var touchIdImpl: () -> Void = {}
    var onValue: (String) -> Void = { _ in }
    var onChange: (() -> Void)?, onEvent: ((Event) -> Void)?
    var isTouchIdVisible = false { didSet { publish() } }
    init(coldStart: Bool = false, clock: @escaping () -> CFTimeInterval = { ProcessInfo.processInfo.systemUptime }, schedule: @escaping (CFTimeInterval, @escaping () -> Void) -> Void = { delay, action in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action) }) {
        (self.coldStart, self.clock, self.schedule) = (coldStart, clock, schedule)
    }
    var isShowingRecovery: Bool { recovery != nil }
    func submit(_ value: String) {
        guard !isVerifying else { return }
        onValue(value)
    }
    var hasRetryHandler: Bool { retry != nil || retryImpl != nil }
    func runRetry() { (retry ?? retryImpl)?() }
    func showRecovery(_ reason: Recovery, retry: (() -> Void)? = nil) {
        setVerifying(false)
        recovery = reason
        self.retry = retry
        publish()
    }

    func hideRecovery() {
        guard recovery != nil else { return }
        (recovery, retry) = (nil, nil)
        publish()
        onEvent?(.cleared)
    }

    func setVerifying(_ verifying: Bool) {
        guard verifying != isVerifying else { return }
        isVerifying = verifying
        if verifying { verifyingSince = clock() }
        transition &+= 1
        publish()
    }

    func rejectPasscode() {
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
    func focusInput() { onEvent?(.focus) }
    func unlock() { onEvent?(.unlocked) }
    private func publish() { onChange?() }
}
