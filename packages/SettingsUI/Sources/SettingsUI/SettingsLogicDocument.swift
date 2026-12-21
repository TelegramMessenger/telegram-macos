import InputDataUI
import Localization
import LoomCore

struct SettingsLogicDocument {
    private final class Strings: LoomEnvironment {
        func localized(_ key: String) -> String { _NSLocalizedString(key) }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            translate(key: key, args.map { argument -> CVarArg in
                if case let .int(number) = argument { return number }
                return argument.text
            })
        }
    }

    private static let strings = Strings()
    private let document: Document?

    init(_ id: String) {
        document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
    }

    func run(_ event: String, _ args: [Value], libraries: LoomLibraries = LoomLibraries(), result: String) -> Value {
        guard let document else { return .null }
        let runtime = LoomRuntime(document: document, environment: Self.strings, libraries: libraries, trust: .app)
        runtime.handle(event, args)
        return runtime.value(of: result) ?? .null
    }
}
