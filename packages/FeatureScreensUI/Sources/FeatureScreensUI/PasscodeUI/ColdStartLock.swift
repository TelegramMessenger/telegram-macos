import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramUtils
import BuildConfig
import InputDataUI
import LoomUI
import TelegramTheme
import PlatformServices

protocol PasscodeLockSession: LoomScreenLibrary {
    var lockModel: ColdStartLockModel { get }
    var screen: LoomScreenController? { get set }
    var closeImpl: () -> Void { get set }
    var dismissQuestion: (() -> Void)? { get set }
    func start()
    func disappear()
}

extension PasscodeLockSession {
    func ask(_ text: String, erase: String? = nil, confirmed: @escaping () -> Void = {}) {
        guard let window = screen?.window else { return }
        var data = ModalAlertData(title: appName, info: text)
        if let erase { (data.ok, data.mode, data.isDestructive, data.needsPress, data.usesExactWidePrimaryActionWidth) = (erase, .confirm(text: L.alert.cancel, isThird: false), true, true, true) }
        dismissQuestion?()
        dismissQuestion = showDismissableModalAlert(for: window, data: data, completion: { [weak self] _ in
            self?.dismissQuestion = nil
            confirmed()
        }, style: .alert.overlaid)
    }

    func performErase(logout: () -> Signal<Bool, NoError>, failedMessage: String) {
        lockModel.setVerifying(true)
        _ = (logout() |> deliverOnMainQueue).start(next: { [weak self] loggedOut in
            if loggedOut {
                delay(0.2, closure: { [weak self] in self?.closeImpl() })
            } else if let self {
                self.lockModel.setVerifying(false)
                self.ask(failedMessage)
            }
        })
    }
}

extension ColdStartLockModel.Recovery {
    init(encryptionStatus: AppEncryptionStatus) {
        switch encryptionStatus {
        case .deviceKeyUnavailable: self = .deviceKeyUnavailable
        case .databaseUnavailable: self = .databaseUnavailable
        case .deviceKeyMissing: self = .deviceKeyMissing
        case .deviceKeyMismatch: self = .deviceKeyMismatch
        case .deviceKeyDamaged: self = .deviceKeyDamaged
        case .damaged: self = .damaged
        default: self = .notReady
        }
    }
}

extension ColdStartLock: PasscodeLockSession {}

public final class ColdStartLock {
    let lockModel = ColdStartLockModel(coldStart: true)
    weak var screen: LoomScreenController?
    var closeImpl: () -> Void = {}, dismissQuestion: (() -> Void)?
    private let verification = PasscodeVerification()
    private let deviceKeyRecovery = DeviceKeyRecovery(log: { Logger.shared.log("DeviceKeyRecovery", $0) })
    private var verificationInProgress: Bool { verification.isInProgress }
    private let logoutImpl:() -> Signal<Bool, NoError>, checkNextValue: (String) -> AppEncryptionStatus
    private let retry: () -> AppEncryptionStatus, passcodeState: () -> AppPasscodeState, quit: () -> Void
    private let initialStatus: AppEncryptionStatus
    private var passcode: AppPasscodeState
    private var unlocked = false, started = false
    private var loggedState: ColdStartLockState?, pendingErase: (() -> Void)?
    public init(status: AppEncryptionStatus, passcode: AppPasscodeState, checkNextValue: @escaping (String) -> AppEncryptionStatus, retry: @escaping () -> AppEncryptionStatus, passcodeState: @escaping () -> AppPasscodeState, quit: @escaping () -> Void = { Platform.current.application.terminate() }, logoutImpl:@escaping()->Signal<Bool, NoError>) {
        self.initialStatus = status
        self.passcode = passcode
        self.checkNextValue = checkNextValue
        self.retry = retry
        self.passcodeState = passcodeState
        self.quit = quit
        self.logoutImpl = logoutImpl
    }
    func start() {
        guard !started else { return }
        started = true
        lockModel.logoutImpl = { [weak self] in self?.presentReset() }

        lockModel.retryImpl = { [weak self] in self?.performRetry() }
        lockModel.quitImpl = { [weak self] in self?.quit() }

        lockModel.onValue = { [weak self] value in
            guard let self, !self.unlocked, !self.deviceKeyRecovery.isActive, !self.lockModel.isShowingRecovery else { return }
            let checkNextValue = self.checkNextValue
            self.performVerification({ checkNextValue(value) }, submittedPasscode: true)
        }
        Logger.shared.log("ColdStartLock", "shown: status \(initialStatus.rawValue), passcode \(passcode.rawValue)")
        if initialStatus == .ok {
            lockModel.showRecovery(.opening)
            Queue.mainQueue().async { [weak self] in self?.performRetry() }
        } else { apply(initialStatus) }
    }

    private func apply(_ status: AppEncryptionStatus) {
        let state = ColdStartLockState(status: status, passcode: passcode)
        if loggedState != state {
            loggedState = state
            Logger.shared.log("ColdStartLock", "status \(status.rawValue), passcode \(passcode.rawValue), screen \(state)")
        }
        if deviceKeyRecovery.handle(status, retry: { [weak self] in
            guard let self else { return }
            self.performVerification(self.deviceKeyRecovery.loggingOutcome(of: self.retry), submittedPasscode: false)
        }, waiting: { [weak self] in self?.lockModel.showRecovery(.waiting) }) {
            if deviceKeyRecovery.isWaiting { lockModel.setVerifying(false) } else { lockModel.showRecovery(.opening) }
            return
        }
        switch state {
        case .unlocked:
            pendingErase = nil
            dismissQuestion?()
            lockModel.hideRecovery()
            unlocked = true
        case .passcode:
            lockModel.setVerifying(false)
            lockModel.hideRecovery()
            focus()
        case .opening: lockModel.showRecovery(.opening)
        case let .unavailable(status), let .unrecoverable(status): lockModel.showRecovery(ColdStartLockModel.Recovery(encryptionStatus: status))
        }
    }

    private func recheckBeforeErase(_ erase: @escaping () -> Void) {
        guard !unlocked else { return }
        deviceKeyRecovery.cancel()
        pendingErase = erase
        if !verificationInProgress { performVerification(retry, submittedPasscode: false) }
    }

    private func performVerification(_ operation: @escaping () -> AppEncryptionStatus, submittedPasscode: Bool) {
        guard !unlocked, !verificationInProgress else { return }
        lockModel.setVerifying(true)
        let passcodeState = self.passcodeState, recheck = pendingErase != nil
        verification.run({ () -> (AppEncryptionStatus, AppPasscodeState?) in
            let status = operation()
            return (status, status == .ok ? nil : passcodeState())
        }, completion: { [weak self] (result: (AppEncryptionStatus, AppPasscodeState?)) in
            guard let self else { return }
            let (status, passcode) = result
            if let passcode { self.passcode = passcode }
            if let erase = self.pendingErase, status != .ok {
                if recheck {
                    self.pendingErase = nil
                    self.lockModel.setVerifying(false)
                    erase()
                } else { self.performVerification(self.retry, submittedPasscode: false) }
                return
            }
            if submittedPasscode && ColdStartLockState(status: status, passcode: self.passcode) == .passcode { self.lockModel.rejectPasscode() } else {
                self.apply(status)
            }
        })
    }
    private func performRetry() { if deviceKeyRecovery.isActive { deviceKeyRecovery.retryNow() } else { performVerification(retry, submittedPasscode: false) } }
    func disappear() {
        deviceKeyRecovery.cancel()
        verification.cancel()
    }
    private func focus() { lockModel.focusInput() }
    private func presentReset() {
        guard !unlocked else { return }
        let information: String
        if coldStartEraseNeedsNoPasscodeConfirmation(passcode) {
            information = L.coldStart.recoveryResetConfirmation + (passcode == .notSet ? "\n\n" + L.coldStart.recoveryResetNoPasscode : "")
        } else {
            information = L.coldStart.passlockControllerEraseConfirmation
        }
        Logger.shared.log("ColdStartLock", "erase requested, passcode \(passcode.rawValue)")
        ask(information, erase: L.coldStart.passlockControllerLogOutAndErase) { [weak self] in
            guard let self, !self.unlocked else { return }
            Logger.shared.log("ColdStartLock", "erase confirmed, passcode \(self.passcode.rawValue); checking the data once more")
            self.recheckBeforeErase { [weak self] in self?.erase() }
        }
    }
    private func erase() {
        guard !unlocked, self.screen?.window != nil else { return }
        Logger.shared.log("ColdStartLock", "erasing, passcode \(passcode.rawValue)")
        deviceKeyRecovery.cancel()
        performErase(logout: logoutImpl, failedMessage: L.coldStart.passlockControllerEraseFailed)
    }
    deinit {
        disappear()
    }
}
