import InputDataUI
import LoomApp

struct SettingsLogicDocument {
    private let document: Document?

    init(_ id: String) {
        document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
    }

    func run(_ event: String, _ args: [Value], libraries: LoomLibraries = LoomLibraries(), result: String) -> Value {
        document.flatMap { Rules(document: $0, environment: LoomStrings.shared, libraries: libraries, trust: .app).run(event, args, reading: result) } ?? .null
    }
}
