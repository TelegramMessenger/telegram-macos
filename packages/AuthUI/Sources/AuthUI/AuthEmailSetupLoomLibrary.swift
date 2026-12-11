import SwiftSignalKit
import TelegramCore
import LoomCore
import LoomTelegram

public final class Auth_EmailSetupSession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var errorRevision = 0
        var takeNext: ((String) -> Void)?
        var takeError: (() -> Void)?
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authEmailSetup.state") { _, _, update in
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("authEmailSetup.submit") { args, _ in
            inputs.takeNext?(args.first?.text ?? "")
        }
        libraries.implementAction("authEmailSetup.edit") { _, _ in
            inputs.takeError?()
        }
        self.libraries = libraries
    }

    public func update(locked: Bool, error: AuthorizationSendEmailCodeError?, takeNext: @escaping (String) -> Void, takeError: @escaping () -> Void) {
        inputs.takeNext = takeNext
        inputs.takeError = takeError
        let kind: String
        switch error {
        case .limitExceeded: kind = "limitExceeded"
        case .invalidEmail: kind = "invalidEmail"
        case .emailNotAllowed: kind = "emailNotAllowed"
        case .codeExpired: kind = "codeExpired"
        case .generic: kind = "generic"
        case .timeout: kind = "timeout"
        case nil: kind = ""
        }
        if error != nil {
            inputs.errorRevision += 1
        }
        inputs.state.set(.record([
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": .string(kind),
            "errorRevision": .int(inputs.errorRevision),
        ]))
    }
}
