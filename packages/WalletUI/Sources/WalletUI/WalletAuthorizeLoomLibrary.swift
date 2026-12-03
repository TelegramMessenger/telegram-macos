import Cocoa
import LoomCore
import LoomTelegram
import LoomUI

@available(macOS 10.15, *)
enum WalletAuthorizeLoomLibrary {
    static let passcodeField = "walletAuthorize.passcode"

    static func make(prompt: WalletUIAuthorizationPrompt) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let activation = WalletAuthorizeActivation()
        libraries.implementAction("walletAuthorize.verify") { args, call in
            let event = args[0].text
            let passcode = (call.origin as? LoomView)?.secretField(passcodeField).text ?? ""
            guard !passcode.isEmpty else {
                call.send(event, [.string("empty"), .int(0)])
                return
            }
            prompt.verify(passcode) { result in
                call.send(event, reply(result))
            }
        }
        libraries.implementAction("walletAuthorize.clear") { _, call in
            (call.origin as? LoomView)?.secretField(passcodeField).clear()
        }
        libraries.implementAction("walletAuthorize.biometrics") { args, call in
            guard let authenticate = prompt.authenticateBiometrics else { return }
            let event = args[0].text
            authenticate { result in
                call.send(event, reply(result))
            }
        }
        libraries.implementAction("walletAuthorize.whenActive") { args, call in
            let event = args[0].text
            activation.wait(for: call.origin as? NSView) {
                call.send(event, [])
            }
        }
        return libraries
    }

    private static func reply(_ result: WalletUIPasscodeVerification) -> [Value] {
        switch result {
        case .authorized:
            return [.string("authorized"), .int(0)]
        case .invalidCode:
            return [.string("invalidCode"), .int(0)]
        case let .cooldown(seconds):
            return [.string("cooldown"), .int(max(0, seconds))]
        case .unavailable:
            return [.string("unavailable"), .int(0)]
        case .cancelled:
            return [.string("cancelled"), .int(0)]
        }
    }
}

private final class WalletAuthorizeActivation {
    private weak var view: NSView?
    private var fire: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var turns = 0

    func wait(for view: NSView?, _ fire: @escaping () -> Void) {
        guard let view else { return }
        self.view = view
        self.fire = fire
        turns = 0
        if observers.isEmpty {
            for name in [NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.check()
                })
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.check()
        }
    }

    private func check() {
        guard let fire else { return }
        guard let view else {
            stop()
            return
        }
        guard let window = view.window else {
            if turns < 30 {
                turns += 1
                DispatchQueue.main.async { [weak self] in
                    self?.check()
                }
            }
            return
        }
        guard NSApp.isActive, window.isKeyWindow else { return }
        stop()
        fire()
    }

    private func stop() {
        fire = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
