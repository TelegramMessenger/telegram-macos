import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram
import LocalAgent

public enum AIAssistantConnectLoomLibrary {
    static func make() -> LoomLibraries {
        let pairing = AIAssistantConnectPairing()
        let libraries = LoomLibraries([LoomTelegramLibraries.ai])
        libraries.implementSource("ai.pairingStatus") { _, call, update in
            guard let origin = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: origin),
                  screen.account is any AccountContextProtocol,
                  let modal = screen.hostModal else { return {} }
            pairing.modal = modal
            let status = pairing.observe(update)
            return {
                status.dispose()
                pairing.end()
            }
        }
        libraries.implementAction("ai.acceptPairing") { args, call in
            guard let origin = call.origin as? NSView,
                  let context = LoomScreenController.owner(of: origin)?.account as? any AccountContextProtocol else { return }
            pairing.accept(in: context.window) { result, error in
                call.send(args[0].text, [.string(result), error?.loomValue ?? .string("")])
            }
        }
        libraries.implementAction("ai.declinePairing") { _, _ in
            pairing.end()
        }
        return libraries
    }
}

private final class AIAssistantConnectPairing {
    private let service = AIAssistantService.shared
    private let request = MetaDisposable()
    weak var modal: ModalViewController?
    private var accepted = false
    private var ended = false

    private var isPresented: Bool {
        guard !ended, let modal, let window = modal.modal?.window else { return false }
        return activeModalControllers(for: window).contains { $0 === modal }
    }

    func observe(_ update: @escaping (Value) -> Void) -> Disposable {
        return (service.connection
        |> map { $0.status?.paired == true }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] paired in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isPresented else { return }
                self.accepted = self.accepted || paired
                update(.bool(paired))
            }
        })
    }

    func accept(in window: Window, reply: @escaping (String, LocalAgentError?) -> Void) {
        guard isPresented else {
            reply("cancelled", nil)
            return
        }
        var replied = false
        let signal = service.pair() |> deliverOnMainQueue |> afterDisposed { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isPresented, !self.accepted, !replied else { return }
                reply("cancelled", nil)
            }
        }
        request.set(showModalProgress(signal: signal, for: window).start(next: { [weak self] _ in
            replied = true
            self?.accepted = true
            if self?.isPresented == true { reply("paired", nil) }
        }, error: { [weak self] error in
            replied = true
            guard self?.isPresented == true else { return }
            reply("failed", error)
        }))
    }

    func end() {
        guard !ended else { return }
        ended = true
        request.dispose()
        if !accepted && service.currentConnection.status?.paired != true {
            _ = service.declinePairing().start()
        }
    }
}
