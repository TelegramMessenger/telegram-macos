import Foundation
import InputDataUI
import Localization
import LoomCore
import PlatformServices

public struct ChatPresentationDocument {
    private let document: Document?
    private let evaluator: LoomDocumentEvaluator

    public init(_ id: String, bundle: Bundle) {
        self.init(id: id, document: try? LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument())
    }

    init(id: String, document: Document?, memoizePureResults: Int = 0) {
        self.document = document
        evaluator = LoomDocumentEvaluator(id: id, document: document, environment: { Language() },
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

    private final class Language: LoomEnvironment {
        var loomLocale: Locale { SystemLanguage.formats }

        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            translate(key: key, args.map { argument -> CVarArg in
                if case let .int(number) = argument { return number }
                return argument.text
            })
        }
    }
}
