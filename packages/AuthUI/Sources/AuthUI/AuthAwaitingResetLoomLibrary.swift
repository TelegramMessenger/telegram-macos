import Cocoa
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
        libraries.implement("awaitingReset.info") { args in
            Auth_AwaitingResetSession.spans(args.first?.text ?? "")
        }
        self.libraries = libraries
    }

    public func update(locked: Bool, protectedUntil: Int32?, number: String?, takeReset: @escaping () -> Void) {
        inputs.takeReset = takeReset
        inputs.state.set(.record([
            "ready": .bool(true),
            "protectedUntil": .int(Int(protectedUntil ?? 0)),
            "number": .string(formatPhoneNumber(number ?? "")),
        ]))
    }

    static func spans(_ text: String) -> Value {
        let parts = text.components(separatedBy: "**")
        var spans: [Value] = []
        for (index, part) in parts.enumerated() where !part.isEmpty {
            let bold = index % 2 == 1 && index < parts.count - 1
            spans.append(.record([
                "text": .string(part),
                "size": .double(bold ? 15 : 13.5),
                "weight": .string(bold ? "medium" : "regular"),
                "color": .string("secondary"),
            ]))
        }
        return .list(spans)
    }
}
