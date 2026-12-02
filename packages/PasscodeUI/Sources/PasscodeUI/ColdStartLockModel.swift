import Foundation
import QuartzCore

final class ColdStartLockModel {
    enum Event: String {
        case rejected = "lockRejected"
        case focus = "lockFocus"
        case cleared = "lockCleared"
        case unlocked = "lockUnlocked"
    }

    static let failedAttemptHold: CFTimeInterval = 1.0

    private(set) var recoveryText: String?
    private(set) var retryTitle: String?
    private(set) var retry: (() -> Void)?
    private(set) var actions: [(title: String, action: () -> Void)] = []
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

    init(clock: @escaping () -> CFTimeInterval = CACurrentMediaTime, schedule: @escaping (CFTimeInterval, @escaping () -> Void) -> Void = { delay, action in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action) }) {
        self.clock = clock
        self.schedule = schedule
    }

    var isShowingRecovery: Bool {
        return recoveryText != nil
    }

    var visibleRetryTitle: String? {
        return retry == nil ? nil : retryTitle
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

    func showRecovery(text: String, retryTitle: String?, retry: (() -> Void)?, actions: [(title: String, action: () -> Void)] = []) {
        setVerifying(false, animated: false)
        recoveryText = text
        self.retry = retry
        if let retryTitle {
            self.retryTitle = retryTitle
        }
        self.actions = actions
        publish()
    }

    func hideRecovery() {
        guard recoveryText != nil else { return }
        recoveryText = nil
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
