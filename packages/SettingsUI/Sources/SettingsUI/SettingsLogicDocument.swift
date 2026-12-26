import InputDataUI
import LoomCore

struct SettingsLogicDocument {
    private let document: Document?

    init(_ id: String) {
        document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
    }

    func run(_ event: String, _ args: [Value], libraries: LoomLibraries = LoomLibraries(), result: String) -> Value {
        guard let document else { return .null }
        let runtime = LoomRuntime(document: document, environment: LoomStrings.shared, libraries: libraries, trust: .app)
        runtime.handle(event, args)
        return runtime.value(of: result) ?? .null
    }
}
