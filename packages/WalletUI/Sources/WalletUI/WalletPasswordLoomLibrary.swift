import Cocoa
import TGUIKit
import SwiftSignalKit
import WalletContext
import LoomCore
import LoomTelegram
import LoomUI

@available(macOS 10.15, *)
func walletPasswordLoomLibrary<Value>(handle: WalletAuthorizedOperationHandle, prompt: Int, window: Window, operation: @escaping (String?) -> Signal<Value, WalletContext.WalletError>, next: @escaping (Value) -> Void, failed: @escaping (WalletContext.WalletError) -> Void, passwordRemoved: @escaping () -> Void) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implementAction("wallet.authorize") { args, call in
        guard handle.isPromptActive(prompt) else { return }
        let event = args[0].text
        let password = (call.origin as? LoomView)?.secretField("wallet.password").text ?? ""
        guard !password.isEmpty else {
            call.send(event, [.string("empty")])
            return
        }
        let finish: (@escaping () -> Void) -> Void = { after in
            handle.finished = true
            call.send(event, [.string("done")])
            DispatchQueue.main.async(execute: after)
        }
        handle.operationDisposable.set((walletModalProgress(signal: operation(password), for: window)
        |> deliverOnMainQueue).start(next: { value in
            guard handle.isPromptActive(prompt) else { return }
            finish { next(value) }
        }, error: { error in
            guard handle.isPromptActive(prompt) else { return }
            switch error {
            case .requestPassword:
                call.send(event, [.string("requestPassword")])
            case .invalidPassword:
                call.send(event, [.string("invalidPassword")])
            case .twoStepAuthMissing:
                handle.releasePrompt(prompt)
                finish { passwordRemoved() }
            default:
                finish { failed(error) }
            }
        }))
    }
    libraries.implementAction("wallet.cancelAuthorization") { _, _ in
        if handle.promptDisappeared(prompt) {
            failed(.authorizationCancelled)
        }
    }
    return libraries
}
