import Foundation
import InputDataUI
import LoomCore

public struct ChatPresentationDocument {
    private let document: Document?
    private let evaluator: LoomDocumentEvaluator

    public init(_ id: String, bundle: Bundle) {
        self.init(id: id, document: try? LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument())
    }

    init(id: String, document: Document?, memoizePureResults: Int = 0) {
        self.document = document
        evaluator = LoomDocumentEvaluator(id: id, document: document, environment: { LoomStrings.shared },
                                          libraries: document?.functions.isEmpty == false ? .standard : nil, trust: .app,
                                          memoizePureResults: memoizePureResults)
    }

    public func value(_ handler: String, _ arguments: [Value], slot: String) -> Value? {
        evaluator.value(handler, arguments, slot: slot)
    }

    public func initial(_ slot: String) -> Value? {
        document?.state.first { $0.name == slot }?.initial
    }

    public func format(_ input: Value) -> Value? {
        value("format", [input], slot: "output")
    }
}
