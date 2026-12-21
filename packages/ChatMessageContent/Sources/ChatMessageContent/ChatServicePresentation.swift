import ChatCore
import Foundation
import LoomCore

enum ChatServicePresentation {
    private static let document = ChatPresentationDocument("chat.service.presentation", bundle: .module)

    static func resolve(_ handler: String, _ facts: [String: Value] = [:]) -> Value? {
        document.value(handler, facts.isEmpty ? [] : [.record(facts)], slot: "output")
    }

    static func text(_ handler: String, _ facts: [String: Value] = [:]) -> String? {
        resolve(handler, facts)?.asString
    }

    static func record(_ handler: String, _ facts: [String: Value]) -> LoomRecord? {
        guard case let .record(record)? = resolve(handler, facts) else { return nil }
        return record
    }
}
