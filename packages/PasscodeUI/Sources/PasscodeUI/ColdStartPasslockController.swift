import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import AlertsUI
import SystemPermissions
import BuildConfig
import LocalAuthentication
import InputDataUI
import GeneralRows


public class ColdStartPasslockController: ModalViewController {
    private let valueDisposable = MetaDisposable()
    private let logoutDisposable = MetaDisposable()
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
    private var loggedState: ColdStartLockState?
    private var pendingErase: (() -> Void)?
    private var resetConfirmationDismiss: (() -> Void)?
    public init(status: AppEncryptionStatus, passcode: AppPasscodeState, checkNextValue: @escaping (String) -> AppEncryptionStatus, retry: @escaping () -> AppEncryptionStatus, passcodeState: @escaping () -> AppPasscodeState, quit: @escaping () -> Void = { NSApp.terminate(nil) }, logoutImpl:@escaping()->Signal<Bool, NoError>) {
        self.initialStatus = status
        self.passcode = passcode
        self.checkNextValue = checkNextValue
        self.retry = retry
        self.passcodeState = passcodeState
        self.quit = quit
        self.logoutImpl = logoutImpl
        super.init(frame: NSMakeRect(0, 0, 350, 350))
        self.bar = .init(height: 0)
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
            self?.showUnavailable(text: strings().deviceKeyRecoveryWaiting + "\n\n" + strings().deviceKeyRecoveryAutomaticContinuation, state: state)
        }) {
            if deviceKeyRecovery.isWaiting {
                genericView.setVerifying(false, animated: false)
            } else {
                showOpening()
            }
            return
        }
        switch state {
        case .unlocked:
            pendingErase = nil
            dismissResetConfirmation()
            genericView.hideRecovery()
            unlocked = true
        case .passcode:
            genericView.isLogoutVisible = true
            genericView.setVerifying(false, animated: false)
            genericView.hideRecovery()
            if let window, let responder = firstResponder() {
                window.makeFirstResponder(responder)
            }
        case .opening:
            showOpening()
        case let .unavailable(status), let .unrecoverable(status):
            showUnavailable(text: recoveryText(status), state: state)
        }
    }

    private func recoveryText(_ status: AppEncryptionStatus) -> String {
        switch status {
        case .deviceKeyUnavailable:
            return strings().coldStartPasslockControllerKeyUnavailable
        case .databaseUnavailable:
            return strings().coldStartPasslockControllerDiskUnavailable
        case .deviceKeyMissing:
            return strings().coldStartPasslockControllerKeyMissing
        case .deviceKeyMismatch:
            return strings().coldStartPasslockControllerKeyMismatch
        case .deviceKeyDamaged:
            return strings().coldStartPasslockControllerKeyDamaged
        case .damaged:
            return strings().coldStartPasslockControllerEncryptionKeyDamaged
        default:
            return strings().coldStartRecoveryNotReady
        }
    }

    private func showOpening() {
        genericView.isLogoutVisible = false
        genericView.showRecovery(text: strings().coldStartRecoveryOpening, retryTitle: nil, retry: nil, actions: [(title: strings().appDelegateQuit, action: { [weak self] in
            self?.quit()
        })])
    }

    private func showUnavailable(text: String, state: ColdStartLockState) {
        genericView.isLogoutVisible = false
        var actions: [(title: String, action: () -> Void)] = []
        if state.offersReset {
            actions.append((title: strings().coldStartRecoveryReset, action: { [weak self] in
                self?.presentReset()
            }))
        }
        if state.offersQuit {
            actions.append((title: strings().appDelegateQuit, action: { [weak self] in
                self?.quit()
            }))
        }
        let retry: (() -> Void)? = state.offersRetry ? { [weak self] in
            self?.performRetry()
        } : nil
        genericView.showRecovery(text: text, retryTitle: retry == nil ? nil : strings().coldStartPasslockControllerTryAgain, retry: retry, actions: actions)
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
        genericView.setVerifying(true, animated: true)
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
                    self.genericView.setVerifying(false, animated: false)
                    erase()
                } else {
                    self.performVerification(self.retry, submittedPasscode: false)
                }
                return
            }
            if submittedPasscode && ColdStartLockState(status: status, passcode: self.passcode) == .passcode {
                self.genericView.rejectPasscode()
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

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        deviceKeyRecovery.cancel()
        verification.cancel()
    }

    public override var isVisualEffectBackground: Bool {
        return false
    }
    
    public override var isFullScreen: Bool {
        return true
    }
    
    public override var background: NSColor {
        return self.containerBackground
    }
    
    private var genericView:PasscodeLockView {
        return self.view as! PasscodeLockView
    }
    
   
    
    private func presentReset() {
        guard !unlocked, let window = self.window else { return }
        let information: String
        if coldStartEraseNeedsNoPasscodeConfirmation(passcode) {
            information = strings().coldStartRecoveryResetConfirmation + (passcode == .notSet ? "\n\n" + strings().coldStartRecoveryResetNoPasscode : "")
        } else {
            information = strings().coldStartPasslockControllerEraseConfirmation
        }
        Logger.shared.log("ColdStartLock", "erase requested, passcode \(passcode.rawValue)")
        var data = ModalAlertData(title: appName, info: information, ok: strings().coldStartPasslockControllerLogOutAndErase, mode: .confirm(text: strings().alertCancel, isThird: false))
        data.isDestructive = true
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
                alert(for: window, info: strings().coldStartPasslockControllerEraseFailed)
            }
        })
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        
        
        genericView.logoutImpl = { [weak self] in
            self?.presentReset()
        }
        
        valueDisposable.set((genericView.value.get() |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let `self` = self, !self.unlocked, !self.deviceKeyRecovery.isActive, !self.genericView.isShowingRecovery else {
                return
            }
            let checkNextValue = self.checkNextValue
            self.performVerification({ checkNextValue(value) }, submittedPasscode: true)
        }))
        
        genericView.update(hasTouchId: false)
        Logger.shared.log("ColdStartLock", "shown: status \(initialStatus.rawValue), passcode \(passcode.rawValue)")
        if initialStatus == .ok {
            showOpening()
            Queue.mainQueue().async { [weak self] in
                self?.performRetry()
            }
        } else {
            apply(initialStatus)
        }
        readyOnce()
        
        
    }
    
    public override var closable: Bool {
        return false
    }
    
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        return .invoked
    }
    
    public override func firstResponder() -> NSResponder? {
        if !(window?.firstResponder is NSText) {
            return genericView.input
        }
        let editor = self.window?.fieldEditor(true, for: genericView.input)
        if window?.firstResponder != editor {
            return genericView.input
        }
        return editor
        
    }
    
    public override var containerBackground: NSColor {
        return theme.colors.background.withAlphaComponent(1.0)
    }
    public override var handleEvents: Bool {
        return true
    }
    
    public override var cornerRadius: CGFloat {
        return 0
    }
    
    public override var handleAllEvents: Bool {
        return true
    }
    
    
    public override var responderPriority: HandlerPriority {
        return .supreme
    }
    
    deinit {
        logoutDisposable.dispose()
        deviceKeyRecovery.cancel()
        verification.cancel()
        valueDisposable.dispose()
        self.window?.removeAllHandlers(for: self)
    }
    
    public override func viewClass() -> AnyClass {
        return PasscodeLockView.self
    }
    
}

