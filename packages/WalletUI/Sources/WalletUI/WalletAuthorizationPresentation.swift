import Foundation
import PlatformServices
import LoomUI
import SwiftSignalKit
import TelegramTheme
import WalletRules
import InputDataUI
import LoomCore
import LoomTelegram

@available(macOS 10.15, *)
enum WalletAuthorizationPresentation {
    static let isPresented = ValuePromise<Bool>(false, ignoreRepeated: true)
    static weak var active: ModalPresentable? {
        didSet { isPresented.set(active != nil) }
    }
}

@available(macOS 10.15, *)
func walletSpinner<T, E>(_ signal: Signal<T, E>, progress: LoomSpinnerBinding?, window: PlatformWindow) -> Signal<T, E> {
    progress?.track(signal, delay: 0) ?? pendingToast(signal, for: window, shouldPresent: { WalletAuthorizationPresentation.active == nil })
}

@available(macOS 10.15, *)
func installWalletAuthorizationPrompt(on libraries: LoomLibraries) {
    libraries.bindSource("app.authorizationPrompt") { emit in
        let shown = WalletAuthorizationPresentation.isPresented.get().start(next: { emit($0) })
        return { shown.dispose() }
    }
}

@available(macOS 10.15, *)
final class WalletPendingControl {
    private(set) var id = ""
    private var controls: [String: LoomSpinnerBinding] = [:]
    private let changed: (String) -> Void

    init(changed: @escaping (String) -> Void) {
        self.changed = changed
    }

    func progress(_ id: String) -> LoomSpinnerBinding {
        if let control = controls[id] {
            return control
        }
        let control = LoomSpinnerBinding { [weak self] active in
            guard let self else { return }
            if active {
                self.id = id
            } else if self.id == id {
                self.id = ""
            }
            self.changed(self.id)
        }
        controls[id] = control
        return control
    }
}

@available(macOS 10.15, *)
@discardableResult
func presentWalletAuthorization(_ prompt: WalletUIAuthorizationPrompt, window: PlatformWindow, completion: @escaping (Bool) -> Void) -> () -> Void {
    let completion = WalletUICompletion(completion)
    guard WalletAuthorizationPresentation.active == nil, let environment = InputDataUIHooks.shared.loomEnvironment(theme) else {
        completion.finish(false)
        return {}
    }
    weak var presented: LoomScreenModal?
    let finish: (Bool) -> Void = { authorized in
        if let presented, WalletAuthorizationPresentation.active === presented {
            WalletAuthorizationPresentation.active = nil
        }
        completion.finish(authorized)
    }
    guard let controller = LoomScreens.modal(
        "wallet.authorize",
        environment: environment,
        native: ["prompt": prompt],
        onResult: { finish($0 == .bool(true)) },
        onClose: { finish(false) }
    ) else {
        completion.finish(false)
        return {}
    }
    presented = controller
    controller.onDeinit = { finish(false) }
    WalletAuthorizationPresentation.active = controller
    LoomScreens.present(controller, for: window)
    return { [weak controller] in
        controller?.close()
    }
}

extension LoomLibraries {
    static func secretPrompt(field: String, empty: [Value] = ["empty"], cancel: (() -> Void)? = nil,
                             biometrics: ((@escaping ([Value]) -> Void) -> Void)? = nil,
                             submit: @escaping (String, @escaping ([Value]) -> Void) -> Void) -> LoomLibraries {
        let bindings = LoomLibraries([LoomTelegramLibraries.app])
        bindings.bindAction("app.submitSecret") { (event: String, call: LoomCall) in
            guard let text = (call.origin as? LoomView)?.secretField(field).text, !text.isEmpty else {
                return call.send(event, empty)
            }
            submit(text) { call.send(event, $0) }
        }
        bindings.bindAction("app.clearSecret") { call in (call.origin as? LoomView)?.secretField(field).clear() }
        bindings.bindAction("app.cancelSecret") { _ in cancel?() }
        if let biometrics {
            let activation = PromptActivation()
            bindings.bindAction("app.whenActive") { (event: String, call: LoomCall) in
                activation.wait(call.origin as? LoomView) { call.send(event, []) }
            }
            bindings.bindAction("app.authenticateBiometrics") { (event: String, call: LoomCall) in
                biometrics { call.send(event, $0) }
            }
        }
        return bindings
    }
}

@available(macOS 10.15, *)
extension WalletUIAuthorizationPrompt {
    var bindings: LoomLibraries {
        LoomLibraries.secretPrompt(field: "walletAuthorize.passcode", empty: ["empty", 0], biometrics: authenticateBiometrics.map { authenticate in
            { reply in authenticate { reply($0.status) } }
        }) { code, reply in verify(code) { reply($0.status) } }
    }
}

private extension WalletUIPasscodeVerification {
    var status: [Value] {
        switch self {
        case .authorized: return ["authorized", 0]
        case .invalidCode: return ["invalidCode", 0]
        case let .cooldown(seconds): return ["cooldown", .int(seconds)]
        case .unavailable: return ["unavailable", 0]
        case .cancelled: return ["cancelled", 0]
        }
    }
}

private final class PromptActivation {
    private var tokens: [NSObjectProtocol] = []
    private var generation = 0

    deinit { stop() }

    private func stop() {
        generation += 1
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
    }

    func wait(_ view: LoomView?, _ fire: @escaping () -> Void) {
        stop()
        let request = generation
        let check: (Int) -> Void = { [weak self, weak view] turns in
            self?.check(view, request: request, turns: turns, fire: fire)
        }
        for name in [Platform.current.application.notification(.windowDidBecomeKey), Platform.current.application.notification(.didBecomeActive)] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in check(0) })
        }
        DispatchQueue.main.async { check(30) }
    }

    private func check(_ view: LoomView?, request: Int, turns: Int, fire: @escaping () -> Void) {
        guard let view, request == generation else { return }
        if let window = view.hostWindow {
            guard window.isKeyWindow, Platform.current.application.isActive else { return }
            stop()
            fire()
        } else if turns > 0 {
            DispatchQueue.main.async { [weak self, weak view] in
                self?.check(view, request: request, turns: turns - 1, fire: fire)
            }
        }
    }
}

extension LoomLibraries {
    static func secretTexts(_ texts: [String], prefix: String, verify: ((LoomScreenController) -> Void)? = nil) -> LoomLibraries {
        let bindings = LoomLibraries([LoomTelegramLibraries.app])
        bindings.bindSource("app.secretTexts") { (hidden: String, emit: LoomEmit) in
            let view = emit.call.origin as? LoomView
            let activity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Secret verification")
            let token = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didHide), object: nil, queue: .main) { _ in
                emit.call.send(hidden, [])
            }
            for (index, text) in texts.enumerated() { view?.setSecretText(text, for: prefix + String(index)) }
            emit(texts.count)
            return { [weak view] in
                NotificationCenter.default.removeObserver(token)
                ProcessInfo.processInfo.endActivity(activity)
                for index in texts.indices { view?.setSecretText(nil, for: prefix + String(index)) }
            }
        }
        bindings.bindAction("app.verifySecretTexts") { call in
            if let screen = call.walletScreen { verify?(screen) }
        }
        return bindings
    }
}
