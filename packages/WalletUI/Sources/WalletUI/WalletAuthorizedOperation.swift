import TelegramContext
import TelegramUtils
import InputDataUI
import Foundation
import LoomUI; import PlatformServices
import SwiftSignalKit
import WalletContext
import WalletRules
import LoomCore

@available(macOS 10.15, *)
func walletErrorFields(_ error: WalletContext.WalletError) -> [String: Value] {
    switch error {
    case .recoveryPhraseOutdated: return ["code": "phraseOutdated"]
    case .twoStepAuthMissing: return ["code": "twoStepMissing"]
    case let .passwordTooFresh(seconds): return ["code": "passwordTooNew", "seconds": .int(Int(seconds))]
    case let .sessionTooFresh(seconds): return ["code": "sessionTooNew", "seconds": .int(Int(seconds))]
    case .backupDisabled: return ["code": "backupDisabled"]
    case .backupNotAvailable: return ["code": "backupUnavailable"]
    case .keyRotationFailed: return ["code": "keyRotationFailed"]
    case .proofInvalid: return ["code": "proofInvalid"]
    case .proofExpired: return ["code": "proofExpired"]
    case .rotationNotFound: return ["code": "rotationPending"]
    case .commentTooLong: return ["code": "commentTooLong"]
    case .commentEncryptionRecipientUnavailable: return ["code": "encryptionRecipientUnavailable"]
    case .commentEncryptionFailed: return ["code": "encryptionFailed"]
    case .commentDecryptionFailed: return ["code": "decryptionFailed"]
    case .walletKeyMismatch: return ["code": "keyMismatch"]
    case .storage(.identityMismatch): return ["code": "identityMismatch"]
    case .storage: return ["code": "storage"]
    case .invalidMnemonic: return ["code": "invalidPhrase"]
    case .unavailable: return ["code": "unavailable"]
    case .network: return ["code": "network"]
    case let .insufficientBalance(required): return ["code": "insufficientBalance", "required": .int(Int(required))]
    default: return ["code": "other"]
    }
}

func walletNoticeRecord(_ handler: String, _ arguments: [Value]) -> Value? {
    LoomMenuHost.evaluate("wallet.notice", bundle: .module, handler: handler, arguments: arguments)
}

func showWalletNotice(_ kind: String, _ fields: [String: Value] = [:], environment: WalletUIEnvironment, for window: PlatformWindow, answered: ((Bool) -> Void)? = nil) {
    var accepted = false
    guard let account = environment.account, let base = (account as? LoomUIContextProviding)?.loomUI,
          LoomScreens.notice(.bundled(id: "wallet.notice", bundle: .module), environment: walletLoomEnvironment(base), account: account, event: "show",
                             arguments: [.string(kind), .record(LoomRecord(fields))], for: window, onResult: { accepted = $0.isTruthy }, onClose: { answered?(accepted) }) else {
        answered?(false)
        return
    }
}

@available(macOS 10.15, *)
func showWalletErrorNotice(_ kind: String, _ error: WalletContext.WalletError, environment: WalletUIEnvironment, for window: PlatformWindow) {
    guard error != .authorizationCancelled else { return }
    showWalletNotice(kind, walletErrorFields(error), environment: environment, for: window)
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
func performWalletAuthorizedOperation<Value>(
    context: any AccountContextProtocol,
    window: PlatformWindow,
    showsProgress: Bool = true,
    progress: LoomSpinnerBinding? = nil,
    operation: @escaping (String?) -> Signal<Value, WalletContext.WalletError>,
    next: @escaping (Value) -> Void,
    failed: @escaping (WalletContext.WalletError) -> Void
) -> Disposable {
    let handle = WalletAuthorizedOperationHandle()
    var retryState = WalletPasswordRetryState()
    var runWithoutPassword: (() -> Void)?

    let presentPrompt: () -> Void = {
        let prompt = handle.beginPrompt()
        let library = LoomLibraries.secretPrompt(field: "wallet.password", cancel: {
            if handle.promptDisappeared(prompt) { failed(.authorizationCancelled) }
        }) { password, report in
            guard handle.isPromptActive(prompt) else { return }
            var settled = false
            let pending = LoomSpinnerBinding { active in
                if !settled, handle.isPromptActive(prompt) { report([active ? "pending" : "paused"]) }
            }
            func finish(_ after: @escaping () -> Void) {
                handle.finished = true
                report(["done"])
                DispatchQueue.main.async(execute: after)
            }
            handle.operationDisposable.set((walletSpinner(operation(password), progress: pending, window: window)
            |> deliverOnMainQueue).start(next: { value in
                settled = true
                if handle.isPromptActive(prompt) { finish { next(value) } }
            }, error: { error in
                settled = true
                guard handle.isPromptActive(prompt) else { return }
                switch error {
                case .requestPassword: report(["requestPassword"])
                case .invalidPassword: report(["invalidPassword"])
                case .twoStepAuthMissing:
                    handle.releasePrompt(prompt)
                    finish {
                        guard retryState.consumeRemovedPasswordRetry() else { return failed(.twoStepAuthMissing) }
                        handle.finished = false
                        runWithoutPassword?()
                    }
                default: finish { failed(error) }
                }
            }))
        }
        installWalletAuthorizationPrompt(on: library)
        guard let modalController = LoomScreens.controller("wallet.password", context: context, native: ["libraries": library], onClose: {
            if handle.promptDisappeared(prompt) {
                failed(.authorizationCancelled)
            }
        }) as? LoomScreenModal else {
            handle.releasePrompt(prompt)
            handle.finished = true
            failed(.authorizationCancelled)
            return
        }
        handle.dismissPrompt = { [weak modalController] in
            modalController?.closeDirectly()
        }
        LoomScreens.present(modalController, for: window)
    }

    runWithoutPassword = {
        let running = showsProgress ? walletSpinner(operation(nil), progress: progress, window: window) : operation(nil)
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
