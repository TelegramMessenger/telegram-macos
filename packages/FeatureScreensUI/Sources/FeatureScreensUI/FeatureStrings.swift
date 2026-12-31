import InputDataUI
import LoomApp

struct FeatureStrings {
    private let document: Document
    init(_ id: String) { document = try! LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument() }
    func callAsFunction(_ event: Value) -> String { Rules(document: document, environment: LoomStrings.shared, libraries: .standard, trust: .app).run("describe", [event], reading: "message")?.text ?? "" }
}
