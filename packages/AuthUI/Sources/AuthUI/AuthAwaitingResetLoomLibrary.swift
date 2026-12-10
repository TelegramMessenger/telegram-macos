import SwiftSignalKit
import PhoneNumberUtils
import LoomCore
import LoomTelegram

public final class Auth_AwaitingResetSession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var takeReset: (() -> Void)?
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("awaitingReset.state") { _, _, update in
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("awaitingReset.reset") { _, _ in
            inputs.takeReset?()
        }
        self.libraries = libraries
    }

    public func update(locked: Bool, protectedUntil: Int32?, number: String?, takeReset: @escaping () -> Void) {
        inputs.takeReset = takeReset
        inputs.state.set(.record([
            "ready": .bool(true),
            "protectedUntil": protectedUntil.map { Value.int(Int($0)) } ?? .null,
            "number": .string(formatPhoneNumber(number ?? "")),
        ]))
    }
}
