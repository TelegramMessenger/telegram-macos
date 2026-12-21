import Foundation
import InputDataUI
import Localization
import LoomCore

enum ChatServicePresentation {
    private static let document = try? LoomScreenSource.bundled(id: "chat.service.presentation", bundle: .module).bundledDocument()
    private static let runtimeKey = "ChatMessageContent.ChatServicePresentation"

    static func resolve(_ handler: String, _ facts: [String: Value] = [:]) -> Value? {
        guard let document else { return nil }
        let thread = Thread.current.threadDictionary
        let runtime: LoomRuntime
        if let cached = thread[runtimeKey] as? LoomRuntime {
            runtime = cached
        } else {
            runtime = LoomRuntime(document: document, environment: Language(), trust: .app)
            thread[runtimeKey] = runtime
        }
        let arguments: [Value] = facts.isEmpty ? [] : [.record(facts)]
        guard runtime.handle(handler, arguments) else { return nil }
        return runtime.value(of: "output")
    }

    static func text(_ handler: String, _ facts: [String: Value] = [:]) -> String? {
        resolve(handler, facts)?.asString
    }

    static func record(_ handler: String, _ facts: [String: Value]) -> LoomRecord? {
        guard case let .record(record)? = resolve(handler, facts) else { return nil }
        return record
    }

    private final class Language: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ arguments: [Value]) -> String? {
            translate(key: key, arguments.map { argument -> CVarArg in
                if case let .int(number) = argument { return number }
                return argument.text
            })
        }
    }
}
