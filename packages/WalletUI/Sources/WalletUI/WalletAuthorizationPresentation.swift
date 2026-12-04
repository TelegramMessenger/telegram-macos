import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import LoomCore

@available(macOS 10.15, *)
enum WalletAuthorizationPresentation {
    static weak var active: ModalViewController?
}

@available(macOS 10.15, *)
func walletModalProgress<T, E>(signal: Signal<T, E>, for window: Window) -> Signal<T, E> {
    return Signal { subscriber in
        let progress = showModalProgress(signal: Signal<Void, NoError>.never(), for: window, shouldPresent: { WalletAuthorizationPresentation.active == nil }).start()
        let operation = (signal |> deliverOnMainQueue).start(next: { value in
            subscriber.putNext(value)
        }, error: { error in
            subscriber.putError(error)
            progress.dispose()
        }, completed: {
            subscriber.putCompletion()
            progress.dispose()
        })
        return ActionDisposable {
            progress.dispose()
            operation.dispose()
        }
    }
}

@available(macOS 10.15, *)
@discardableResult
public func presentWalletAuthorization(_ prompt: WalletUIAuthorizationPrompt, window: Window, completion: @escaping (Bool) -> Void) -> () -> Void {
    let completion = WalletUICompletion(completion)
    guard WalletAuthorizationPresentation.active == nil, let environment = InputDataUIHooks.shared.loomEnvironment(theme) else {
        completion.finish(false)
        return {}
    }
    weak var presented: LoomModalController?
    let finish: (Bool) -> Void = { authorized in
        if let presented, WalletAuthorizationPresentation.active === presented {
            WalletAuthorizationPresentation.active = nil
        }
        completion.finish(authorized)
    }
    WalletLoomScreens.ensureRegistered()
    guard let controller = LoomScreens.modal(
        "wallet.authorize",
        environment: environment,
        native: ["prompt": prompt],
        onResult: { finish($0 == .bool(true)) },
        onClose: { finish(false) }
    ) as? LoomModalController else {
        completion.finish(false)
        return {}
    }
    presented = controller
    controller.onDeinit = { finish(false) }
    WalletAuthorizationPresentation.active = controller
    showModal(with: controller, for: window)
    return { [weak controller] in
        controller?.close()
    }
}
