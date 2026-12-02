import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import Localization
import Postbox
import TelegramCore
import Cocoa
import TGUIKit
import SwiftSignalKit
import WalletContext
import AppAnalytics

@available(macOS 10.15, *)
public func walletAuthorizationErrorMessage(_ error: WalletContext.WalletError) -> (title: String, text: String)? {
    switch error {
    case .recoveryPhraseOutdated:
        return (L.wallet.authorizedOperationPhraseChangedTitle, L.wallet.authorizedOperationPhraseChangedInfo)
    case .twoStepAuthMissing:
        return (L.wallet.authorizedOperationTwoStepRequiredTitle, L.wallet.authorizedOperationTwoStepRequiredInfo)
    case let .passwordTooFresh(timeout):
        return (L.wallet.authorizedOperationPasswordTooNewTitle, L.wallet.authorizedOperationPasswordTooNewInfo(timeIntervalString(Int(timeout))))
    case let .sessionTooFresh(timeout):
        return (L.wallet.authorizedOperationSessionTooNewTitle, L.wallet.authorizedOperationSessionTooNewInfo(timeIntervalString(Int(timeout))))
    case .backupDisabled:
        return (L.wallet.authorizedOperationBackupDisabledTitle, L.wallet.authorizedOperationBackupDisabledInfo)
    case .backupNotAvailable:
        return (L.wallet.authorizedOperationBackupUnavailableTitle, L.wallet.authorizedOperationBackupUnavailableInfo)
    case .keyRotationFailed:
        return (L.wallet.authorizedOperationKeyRotationFailedTitle, L.wallet.authorizedOperationKeyRotationFailedInfo)
    case .proofInvalid:
        return (L.wallet.authorizedOperationProofInvalidTitle, L.wallet.authorizedOperationProofInvalidInfo)
    case .proofExpired:
        return (L.wallet.authorizedOperationProofExpiredTitle, L.wallet.authorizedOperationProofExpiredInfo)
    case .rotationNotFound:
        return (L.wallet.authorizedOperationRotationPendingTitle, L.wallet.authorizedOperationRotationPendingInfo)
    case .commentTooLong:
        return (L.wallet.authorizedOperationCommentTooLongTitle, L.wallet.authorizedOperationCommentTooLongInfo)
    case .commentEncryptionRecipientUnavailable:
        return (L.wallet.authorizedOperationEncryptFailedTitle, L.wallet.authorizedOperationEncryptRecipientUnavailableInfo)
    case .commentEncryptionFailed:
        return (L.wallet.authorizedOperationEncryptFailedTitle, L.wallet.authorizedOperationEncryptFailedInfo)
    case .commentDecryptionFailed:
        return (L.wallet.authorizedOperationDecryptFailedTitle, L.wallet.authorizedOperationDecryptFailedInfo)
    case .walletKeyMismatch:
        return (L.wallet.authorizedOperationWalletKeyChangedTitle, L.wallet.authorizedOperationWalletKeyChangedInfo)
    default:
        return nil
    }
}

@available(macOS 10.15, *)
public func presentWalletAuthorizationError(environment: WalletUIEnvironment, _ error: WalletContext.WalletError, window: Window, fallbackTitle: String, fallbackText: String) {
    guard error != .authorizationCancelled else {
        return
    }
    let message = walletAuthorizationErrorMessage(error) ?? (title: fallbackTitle, text: fallbackText)
    environment.alert(for: window, header: message.title, info: message.text)
}

@available(macOS 10.15, *)
func walletBackupEnableErrorMessage(_ error: WalletContext.WalletError) -> (title: String, text: String) {
    switch error {
    case .walletKeyMismatch, .recoveryPhraseOutdated, .storage(.identityMismatch), .proofInvalid:
        return (L.wallet.authorizedOperationBackupVerifyFailedTitle, L.wallet.authorizedOperationBackupVerifyFailedInfo)
    case .rotationNotFound:
        return (L.wallet.authorizedOperationRotationPendingTitle, L.wallet.authorizedOperationBackupRotationPendingInfo)
    case .proofExpired:
        return (L.wallet.authorizedOperationProofExpiredTitle, L.wallet.authorizedOperationBackupProofExpiredInfo)
    case .invalidMnemonic:
        return (L.wallet.authorizedOperationInvalidPhraseTitle, L.wallet.authorizedOperationInvalidPhraseInfo)
    case .unavailable:
        return (L.wallet.authorizedOperationWalletChangedTitle, L.wallet.authorizedOperationWalletChangedInfo)
    default:
        return walletAuthorizationErrorMessage(error) ?? (L.wallet.authorizedOperationEnableBackupFailedTitle, L.wallet.authorizedOperationCheckNetworkInfo)
    }
}

@available(macOS 10.15, *)
func presentWalletBackupEnableError(environment: WalletUIEnvironment, _ error: WalletContext.WalletError, window: Window, retry: @escaping () -> Void, enterSecretPhrase: @escaping () -> Void) {
    guard error != .authorizationCancelled else {
        return
    }
    let message = walletBackupEnableErrorMessage(error)
    switch error {
    case .walletKeyMismatch, .storage(.identityMismatch), .proofInvalid, .invalidMnemonic, .rotationNotFound:
        environment.verifyAlert(for: window, header: message.title, information: message.text, ok: L.wallet.authorizedOperationEnterCurrentPhrase, cancel: L.wallet.authorizedOperationCancel, successHandler: { _ in
            enterSecretPhrase()
        })
    case .proofExpired, .network:
        environment.verifyAlert(for: window, header: message.title, information: message.text, ok: L.wallet.authorizedOperationRetry, cancel: L.wallet.authorizedOperationCancel, successHandler: { _ in
            retry()
        })
    default:
        environment.alert(for: window, header: message.title, info: message.text)
    }
}

final class WalletAuthorizedOperationHandle {
    let operationDisposable = MetaDisposable()
    var finished: Bool = false
    var dismissPrompt: (() -> Void)?
    private var activePrompt = 0
    private var lastPrompt = 0

    func beginPrompt() -> Int {
        lastPrompt += 1
        activePrompt = lastPrompt
        return lastPrompt
    }

    func releasePrompt(_ prompt: Int) {
        if activePrompt == prompt {
            activePrompt = 0
        }
    }

    func isPromptActive(_ prompt: Int) -> Bool {
        return activePrompt == prompt && !finished
    }

    func promptDisappeared(_ prompt: Int) -> Bool {
        guard isPromptActive(prompt) else {
            return false
        }
        activePrompt = 0
        finished = true
        operationDisposable.set(nil)
        return true
    }

    func dispose(enqueue: (@escaping () -> Void) -> Void) {
        operationDisposable.dispose()
        enqueue {
            self.finished = true
            self.dismissPrompt?()
            self.dismissPrompt = nil
        }
    }
}

@discardableResult
@available(macOS 10.15, *)
public func performWalletAuthorizedOperation<Value>(
    context: any AccountContextProtocol, environment: WalletUIEnvironment,
    window: Window,
    showsProgress: Bool = true,
    operation: @escaping (String?) -> Signal<Value, WalletContext.WalletError>,
    next: @escaping (Value) -> Void,
    failed: @escaping (WalletContext.WalletError) -> Void
) -> Disposable {
    let handle = WalletAuthorizedOperationHandle()
    var retryState = WalletPasswordRetryState()
    var runWithoutPassword: (() -> Void)?

    let presentPrompt: () -> Void = {
        let prompt = handle.beginPrompt()
        let library = walletPasswordLoomLibrary(handle: handle, prompt: prompt, window: window, operation: operation, next: next, failed: failed, passwordRemoved: {
            guard retryState.consumeRemovedPasswordRetry() else {
                failed(.twoStepAuthMissing)
                return
            }
            handle.finished = false
            runWithoutPassword?()
        })
        guard let modalController = WalletPasswordPrompt(context: context, library: library, onClose: {
            if handle.promptDisappeared(prompt) {
                failed(.authorizationCancelled)
            }
        }) else {
            handle.releasePrompt(prompt)
            handle.finished = true
            failed(.authorizationCancelled)
            return
        }
        handle.dismissPrompt = { [weak modalController] in
            modalController?.closeDirectly()
        }
        showModal(with: modalController, for: window)
    }

    runWithoutPassword = {
        let running = showsProgress ? walletModalProgress(signal: operation(nil), for: window) : operation(nil)
        handle.operationDisposable.set((running
        |> deliverOnMainQueue).start(next: { value in
            handle.finished = true
            next(value)
        }, error: { error in
            if error == .requestPassword {
                presentPrompt()
            } else {
                handle.finished = true
                failed(error)
            }
        }))
    }

    runWithoutPassword?()

    return ActionDisposable {
        handle.dispose(enqueue: { Queue.mainQueue().async($0) })
        Queue.mainQueue().async {
            runWithoutPassword = nil
        }
    }
}
