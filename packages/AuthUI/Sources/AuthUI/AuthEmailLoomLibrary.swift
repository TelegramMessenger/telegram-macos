import Cocoa
import SwiftSignalKit
import TelegramCore
import LoomCore
import LoomTelegram
import LoomUI

public final class Auth_EmailSession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var lastError = ""
        var errorRevision = 0
        var takeNext: ((String) -> Void)?
        var takeError: (() -> Void)?
        var takeReset: (() -> Void)?
        let secret = LoomSecretField()
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authEmail.state") { _, call, update in
            (call.origin as? LoomView)?.bindSecretField("authEmail.code", inputs.secret)
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        inputs.secret.onSubmit = { [weak inputs] code in
            inputs?.takeNext?(code)
        }
        libraries.implementAction("authEmail.submit") { _, _ in
            inputs.secret.submit()
        }
        libraries.implementAction("authEmail.edit") { _, _ in
            inputs.takeError?()
        }
        libraries.implementAction("authEmail.reset") { _, _ in
            inputs.takeReset?()
        }
        self.libraries = libraries
    }

    public func update(locked: Bool, error: PasswordRecoveryError?, pattern: String, takeNext: @escaping (String) -> Void, takeError: @escaping () -> Void, takeReset: @escaping () -> Void) {
        inputs.takeNext = takeNext
        inputs.takeError = takeError
        inputs.takeReset = takeReset
        let kind: String
        switch error {
        case .invalidCode: kind = "invalid"
        case .expired: kind = "expired"
        case .limitExceeded: kind = "flood"
        case .generic: kind = "generic"
        case nil: kind = ""
        }
        if !kind.isEmpty {
            inputs.lastError = kind
            inputs.errorRevision += 1
        }
        inputs.state.set(.record([
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": .string(kind),
            "errorRevision": .int(inputs.errorRevision),
            "lastError": .string(inputs.lastError),
            "pattern": .string(pattern),
        ]))
    }
}
