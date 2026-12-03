import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramUtils
import AlertsUI
import BuildConfig

final class ColdStartLock {
    let lockModel = ColdStartLockModel()
    var windowProvider: () -> Window? = { nil }
    var closeImpl: () -> Void = {}
    private let verification = PasscodeVerification()
    private let deviceKeyRecovery = DeviceKeyRecovery(log: { Logger.shared.log("DeviceKeyRecovery", $0) })
    private var verificationInProgress: Bool { verification.isInProgress }

    private let logoutImpl:() -> Signal<Bool, NoError>
    private let checkNextValue: (String) -> AppEncryptionStatus
    private let retry: () -> AppEncryptionStatus
    private let passcodeState: () -> AppPasscodeState
    private let quit: () -> Void
    private let initialStatus: AppEncryptionStatus
    private var passcode: AppPasscodeState
    private var unlocked = false
    private var started = false
    private var loggedState: ColdStartLockState?
    private var pendingErase: (() -> Void)?
    private var resetConfirmationDismiss: (() -> Void)?

    init(status: AppEncryptionStatus, passcode: AppPasscodeState, checkNextValue: @escaping (String) -> AppEncryptionStatus, retry: @escaping () -> AppEncryptionStatus, passcodeState: @escaping () -> AppPasscodeState, quit: @escaping () -> Void, logoutImpl:@escaping()->Signal<Bool, NoError>) {
        self.initialStatus = status
        self.passcode = passcode
        self.checkNextValue = checkNextValue
        self.retry = retry
        self.passcodeState = passcodeState
        self.quit = quit
        self.logoutImpl = logoutImpl
    }

    private var window: Window? {
        return windowProvider()
    }

    func start() {
        guard !started else { return }
        started = true

        lockModel.logoutImpl = { [weak self] in
            self?.presentReset()
        }

        lockModel.onValue = { [weak self] value in
            guard let `self` = self, !self.unlocked, !self.deviceKeyRecovery.isActive, !self.lockModel.isShowingRecovery else {
                return
            }
            let checkNextValue = self.checkNextValue
            self.performVerification({ checkNextValue(value) }, submittedPasscode: true)
        }

        Logger.shared.log("ColdStartLock", "shown: status \(initialStatus.rawValue), passcode \(passcode.rawValue)")
        if initialStatus == .ok {
            showOpening()
            Queue.mainQueue().async { [weak self] in
                self?.performRetry()
            }
        } else {
            apply(initialStatus)
        }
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
        }, waiting: { [weak self] in
            self?.showUnavailable(text: L.deviceKeyRecovery.waiting + "\n\n" + L.deviceKeyRecovery.automaticContinuation, state: state)
        }) {
            if deviceKeyRecovery.isWaiting {
                lockModel.setVerifying(false, animated: false)
            } else {
                showOpening()
            }
            return
        }
        switch state {
        case .unlocked:
            pendingErase = nil
            dismissResetConfirmation()
            lockModel.hideRecovery()
            unlocked = true
        case .passcode:
            lockModel.isLogoutVisible = true
            lockModel.setVerifying(false, animated: false)
            lockModel.hideRecovery()
            focus()
        case .opening:
            showOpening()
        case let .unavailable(status), let .unrecoverable(status):
            showUnavailable(text: recoveryText(status), state: state)
        }
    }

    private func recoveryText(_ status: AppEncryptionStatus) -> String {
        switch status {
        case .deviceKeyUnavailable:
            return L.coldStart.passlockControllerKeyUnavailable
        case .databaseUnavailable:
            return L.coldStart.passlockControllerDiskUnavailable
        case .deviceKeyMissing:
            return L.coldStart.passlockControllerKeyMissing
        case .deviceKeyMismatch:
            return L.coldStart.passlockControllerKeyMismatch
        case .deviceKeyDamaged:
            return L.coldStart.passlockControllerKeyDamaged
        case .damaged:
            return L.coldStart.passlockControllerEncryptionKeyDamaged
        default:
            return L.coldStart.recoveryNotReady
        }
    }

    private func showOpening() {
        lockModel.isLogoutVisible = false
        lockModel.showRecovery(text: L.coldStart.recoveryOpening, retryTitle: nil, retry: nil, actions: [(title: L.appDelegate.quit, action: { [weak self] in
            self?.quit()
        })])
    }

    private func showUnavailable(text: String, state: ColdStartLockState) {
        lockModel.isLogoutVisible = false
        var actions: [(title: String, action: () -> Void)] = []
        if state.offersReset {
            actions.append((title: L.coldStart.recoveryReset, action: { [weak self] in
                self?.presentReset()
            }))
        }
        if state.offersQuit {
            actions.append((title: L.appDelegate.quit, action: { [weak self] in
                self?.quit()
            }))
        }
        let retry: (() -> Void)? = state.offersRetry ? { [weak self] in
            self?.performRetry()
        } : nil
        lockModel.showRecovery(text: text, retryTitle: retry == nil ? nil : L.coldStart.passlockControllerTryAgain, retry: retry, actions: actions)
    }

    private func recheckBeforeErase(_ erase: @escaping () -> Void) {
        guard !unlocked else { return }
        deviceKeyRecovery.cancel()
        pendingErase = erase
        if !verificationInProgress {
            performVerification(retry, submittedPasscode: false)
        }
    }

    private func performVerification(_ operation: @escaping () -> AppEncryptionStatus, submittedPasscode: Bool) {
        guard !unlocked, !verificationInProgress else { return }
        lockModel.setVerifying(true, animated: true)
        let passcodeState = self.passcodeState
        let recheck = pendingErase != nil
        verification.run({ () -> (AppEncryptionStatus, AppPasscodeState?) in
            let status = operation()
            return (status, status == .ok ? nil : passcodeState())
        }, completion: { [weak self] (result: (AppEncryptionStatus, AppPasscodeState?)) in
            guard let self else { return }
            let (status, passcode) = result
            if let passcode {
                self.passcode = passcode
            }
            if let erase = self.pendingErase, status != .ok {
                if recheck {
                    self.pendingErase = nil
                    self.lockModel.setVerifying(false, animated: false)
                    erase()
                } else {
                    self.performVerification(self.retry, submittedPasscode: false)
                }
                return
            }
            if submittedPasscode && ColdStartLockState(status: status, passcode: self.passcode) == .passcode {
                self.lockModel.rejectPasscode()
            } else {
                self.apply(status)
            }
        })
    }

    private func performRetry() {
        if deviceKeyRecovery.isActive {
            deviceKeyRecovery.retryNow()
        } else {
            performVerification(retry, submittedPasscode: false)
        }
    }

    func disappear() {
        deviceKeyRecovery.cancel()
        verification.cancel()
    }

    private func focus() {
        lockModel.focusInput()
    }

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
        data.isDestructive = true
        data.usesExactWidePrimaryActionWidth = true
        dismissResetConfirmation()
        resetConfirmationDismiss = showDismissableModalAlert(for: window, data: data, completion: { [weak self] _ in
            guard let self, !self.unlocked else { return }
            self.resetConfirmationDismiss = nil
            Logger.shared.log("ColdStartLock", "erase confirmed, passcode \(self.passcode.rawValue); checking the data once more")
            self.recheckBeforeErase { [weak self] in
                self?.erase()
            }
        }, cancel: { [weak self] in
            self?.resetConfirmationDismiss = nil
        })
    }

    private func dismissResetConfirmation() {
        let dismiss = resetConfirmationDismiss
        resetConfirmationDismiss = nil
        dismiss?()
    }

    private func erase() {
        guard !unlocked, let window = self.window else { return }
        Logger.shared.log("ColdStartLock", "erasing, passcode \(passcode.rawValue)")
        deviceKeyRecovery.cancel()
        _ = showModalProgress(signal: self.logoutImpl(), for: window).start(next: { [weak self] loggedOut in
            if loggedOut {
                delay(0.2, closure: { [weak self] in
                    self?.close()
                })
            } else if let window = self?.window {
                alert(for: window, info: L.coldStart.passlockControllerEraseFailed)
            }
        })
    }

    private func close() {
        closeImpl()
    }

    deinit {
        deviceKeyRecovery.cancel()
        verification.cancel()
    }
}
