import Cocoa
import SwiftSignalKit
import TelegramCore
import LoomCore
import LoomTelegram
import LoomUI

public final class Auth_PasswordEntrySession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var record: [String: Value] = [:]
        var reset = false
        var locked = false
        var errorRevision = 0
        var takeNext: ((String) -> Void)?
        var takeError: (() -> Void)?
        var takeForgot: ((Bool, @escaping () -> Void) -> Void)?
        let secret = LoomSecretField()

        func publish() {
            var record = self.record
            record["reset"] = .bool(reset)
            state.set(.record(record))
        }
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authPassword.state") { _, call, update in
            (call.origin as? LoomView)?.bindSecretField("authPassword.password", inputs.secret)
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        inputs.secret.onSubmit = { [weak inputs] password in
            guard let inputs, !inputs.locked, !password.isEmpty else { return }
            inputs.takeNext?(password)
        }
        libraries.implementAction("authPassword.submit") { _, _ in
            inputs.secret.submit()
        }
        libraries.implementAction("authPassword.edit") { _, _ in
            if !inputs.locked { inputs.takeError?() }
        }
        libraries.implementAction("authPassword.forgot") { [inputs] _, _ in
            inputs.takeForgot?(inputs.reset, { [weak inputs] in
                inputs?.reset = true
                inputs?.publish()
            })
        }
        self.libraries = libraries
    }

    public func update(locked: Bool, error: AuthorizationPasswordVerificationError?, hint: String?, takeNext: @escaping (String) -> Void, takeError: @escaping () -> Void, takeForgot: @escaping (Bool, @escaping () -> Void) -> Void) {
        inputs.takeNext = takeNext
        inputs.takeError = takeError
        inputs.takeForgot = takeForgot
        inputs.locked = locked
        if error != nil { inputs.errorRevision += 1 }
        let kind: String
        switch error {
        case .invalidPassword: kind = "invalid"
        case .limitExceeded: kind = "flood"
        case .generic: kind = "generic"
        case nil: kind = ""
        }
        inputs.record = [
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": .string(kind),
            "errorRevision": .int(inputs.errorRevision),
            "hint": .string(hint ?? ""),
        ]
        inputs.publish()
    }
}
