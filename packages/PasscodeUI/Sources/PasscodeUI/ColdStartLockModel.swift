import Foundation
import QuartzCore

final class ColdStartLockModel {
    enum Recovery: String {
        case opening
        case waiting
        case deviceKeyUnavailable
        case databaseUnavailable
        case deviceKeyMissing
        case deviceKeyMismatch
        case deviceKeyDamaged
        case damaged
        case notReady
    }

    enum RecoveryAction: String {
        case reset
        case quit
    }

    enum Event: String {
        case rejected = "lockRejected"
        case focus = "lockFocus"
        case cleared = "lockCleared"
        case unlocked = "lockUnlocked"
    }

    static let failedAttemptHold: CFTimeInterval = 1.0

    let coldStart: Bool
    private(set) var recovery: Recovery?
    private(set) var retry: (() -> Void)?
    private(set) var actions: [(kind: RecoveryAction, action: () -> Void)] = []
    private(set) var isVerifying = false
    private var verifyingSince: CFTimeInterval = 0
    private var transition = 0
    private let clock: () -> CFTimeInterval
    private let schedule: (CFTimeInterval, @escaping () -> Void) -> Void
    var logoutImpl: () -> Void = {}
    var touchIdImpl: () -> Void = {}
    var onValue: (String) -> Void = { _ in }
    var onChange: (() -> Void)?
    var onEvent: ((Event) -> Void)?
    var isLogoutVisible = true {
        didSet { publish() }
    }
    var isTouchIdVisible = false {
        didSet { publish() }
    }

    init(coldStart: Bool = false, clock: @escaping () -> CFTimeInterval = CACurrentMediaTime, schedule: @escaping (CFTimeInterval, @escaping () -> Void) -> Void = { delay, action in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action) }) {
        self.coldStart = coldStart
        self.clock = clock
        self.schedule = schedule
    }

    var isShowingRecovery: Bool {
        return recovery != nil
    }

    func submit(_ value: String) {
        guard !isVerifying else { return }
        onValue(value)
    }

    func runRetry() {
        retry?()
    }

    func runAction(at index: Int) {
        guard actions.indices.contains(index) else { return }
        actions[index].action()
    }

    func showRecovery(_ reason: Recovery, retry: (() -> Void)? = nil, actions: [(kind: RecoveryAction, action: () -> Void)] = []) {
        setVerifying(false, animated: false)
        recovery = reason
        self.retry = retry
        self.actions = actions
        publish()
    }

    func hideRecovery() {
        guard recovery != nil else { return }
        recovery = nil
        retry = nil
        actions = []
        publish()
        onEvent?(.cleared)
    }

    func setVerifying(_ verifying: Bool, animated: Bool) {
        guard verifying != isVerifying else { return }
        isVerifying = verifying
        if verifying {
            verifyingSince = clock()
        }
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
            self.setVerifying(false, animated: true)
            self.onEvent?(.rejected)
        }
        let remaining = max(0, verifyingSince + ColdStartLockModel.failedAttemptHold - clock())
        if remaining > 0 {
            schedule(remaining, finish)
        } else {
            finish()
        }
    }

    func focusInput() {
        onEvent?(.focus)
    }

    func unlock() {
        onEvent?(.unlocked)
    }

    private func publish() {
        onChange?()
    }
}
