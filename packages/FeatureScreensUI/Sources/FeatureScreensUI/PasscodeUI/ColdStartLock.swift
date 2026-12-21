import Foundation
import LoomAppKit
import TelegramCore
import SwiftSignalKit
import TelegramUtils
import BuildConfig
import InputDataUI
import TelegramTheme
import PlatformServices

protocol PasscodeLockSession: AnyObject {
    var lockModel: ColdStartLockModel { get }
    var windowProvider: () -> Window? { get set }
    var closeImpl: () -> Void { get set }
    func start()
    func disappear()
}

extension ColdStartLock: PasscodeLockSession {}

public final class ColdStartLock {
    let lockModel = ColdStartLockModel(coldStart: true)
    var windowProvider: () -> Window? = { nil }, closeImpl: () -> Void = {}
    private let verification = PasscodeVerification()
    private let deviceKeyRecovery = DeviceKeyRecovery(log: { Logger.shared.log("DeviceKeyRecovery", $0) })
    private var verificationInProgress: Bool { verification.isInProgress }
    private let logoutImpl:() -> Signal<Bool, NoError>, checkNextValue: (String) -> AppEncryptionStatus
    private let retry: () -> AppEncryptionStatus, passcodeState: () -> AppPasscodeState, quit: () -> Void
    private let initialStatus: AppEncryptionStatus
    private var passcode: AppPasscodeState
    private var unlocked = false, started = false
    private var loggedState: ColdStartLockState?, pendingErase: (() -> Void)?, resetConfirmationDismiss: (() -> Void)?
    public init(status: AppEncryptionStatus, passcode: AppPasscodeState, checkNextValue: @escaping (String) -> AppEncryptionStatus, retry: @escaping () -> AppEncryptionStatus, passcodeState: @escaping () -> AppPasscodeState, quit: @escaping () -> Void = { Platform.current.application.terminate() }, logoutImpl:@escaping()->Signal<Bool, NoError>) {
        self.initialStatus = status
        self.passcode = passcode
        self.checkNextValue = checkNextValue
        self.retry = retry
        self.passcodeState = passcodeState
        self.quit = quit
        self.logoutImpl = logoutImpl
    }
    private var window: Window? { windowProvider() }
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
            dismissResetConfirmation()
            lockModel.hideRecovery()
            unlocked = true
        case .passcode:
            lockModel.setVerifying(false)
            lockModel.hideRecovery()
            focus()
        case .opening: lockModel.showRecovery(.opening)
        case let .unavailable(status), let .unrecoverable(status): lockModel.showRecovery(recoveryReason(status))
        }
    }

    private func recoveryReason(_ status: AppEncryptionStatus) -> ColdStartLockModel.Recovery {
        switch status {
        case .deviceKeyUnavailable: return .deviceKeyUnavailable
        case .databaseUnavailable: return .databaseUnavailable
        case .deviceKeyMissing: return .deviceKeyMissing
        case .deviceKeyMismatch: return .deviceKeyMismatch
        case .deviceKeyDamaged: return .deviceKeyDamaged
        case .damaged: return .damaged
        default: return .notReady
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
        guard !unlocked, let window = self.window else { return }
        let information: String
        if coldStartEraseNeedsNoPasscodeConfirmation(passcode) {
            information = L.coldStart.recoveryResetConfirmation + (passcode == .notSet ? "\n\n" + L.coldStart.recoveryResetNoPasscode : "")
        } else {
            information = L.coldStart.passlockControllerEraseConfirmation
        }
        Logger.shared.log("ColdStartLock", "erase requested, passcode \(passcode.rawValue)")
        var data = ModalAlertData(title: appName, info: information, ok: L.coldStart.passlockControllerLogOutAndErase, mode: .confirm(text: L.alert.cancel, isThird: false))
        (data.isDestructive, data.usesExactWidePrimaryActionWidth) = (true, true)
        dismissResetConfirmation()
        resetConfirmationDismiss = showDismissableModalAlert(for: window, data: data, completion: { [weak self] _ in
            guard let self, !self.unlocked else { return }
            self.resetConfirmationDismiss = nil
            Logger.shared.log("ColdStartLock", "erase confirmed, passcode \(self.passcode.rawValue); checking the data once more")
            self.recheckBeforeErase { [weak self] in self?.erase() }
        }, cancel: { [weak self] in self?.resetConfirmationDismiss = nil })
    }
    private func dismissResetConfirmation() {
        let dismiss = resetConfirmationDismiss
        resetConfirmationDismiss = nil
        dismiss?()
    }
    private func erase() {
        guard !unlocked, self.window != nil else { return }
        Logger.shared.log("ColdStartLock", "erasing, passcode \(passcode.rawValue)")
        deviceKeyRecovery.cancel()
        lockModel.setVerifying(true)
        _ = (self.logoutImpl() |> deliverOnMainQueue).start(next: { [weak self] loggedOut in
            if loggedOut { delay(0.2, closure: { [weak self] in self?.close() }) } else if let self, let window = self.window {
                self.lockModel.setVerifying(false)
                LoomAppUI.info(L.coldStart.passlockControllerEraseFailed, for: window)
            }
        })
    }
    private func close() { closeImpl() }
    deinit {
        deviceKeyRecovery.cancel()
        verification.cancel()
    }
}
