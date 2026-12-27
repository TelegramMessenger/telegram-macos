import Foundation
import LoomCompiler
import LoomCore
@testable import ReactionsLayout

enum ReactionDocument {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("../ChatUI/Sources/ChatUI/Loom")

    static func rules() throws -> ReactionRules {
        let source = try String(contentsOf: folder.appendingPathComponent("chat.reaction.layout.loom"), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        let evaluator = LoomDocumentEvaluator(id: "chat.reaction.layout", document: try LoomCompiler.compile(source), trust: .app)
        return ReactionRules { evaluator.value($0, $1, slot: "plan") }
    }
}

func reaction(_ id: String, _ count: Int32 = 1, order: Int? = nil, kind: ReactionFacts<String>.Kind = .builtin) -> ReactionFacts<String> {
    ReactionFacts(id: id, kind: kind, isEmpty: id.isEmpty, count: count, chosenOrder: order)
}
