import Foundation
import LoomPlugins

struct StudioDiagnosticHint: Decodable {
    enum Category: String { case plugin, compiler }
    private enum Field: String, Decodable { case declaredPermission, requiredReadPermission, viewBudget }
    private static let catalog = StudioResources.decode([String: [Self]].self, "studio-hints.json")

    private let prefixes: [String]?
    private let any: [String]?
    private let all: [String]?
    private let field: Field?
    private let text: String

    static func find(_ category: Category, _ message: String) -> String {
        let lower = message.lowercased()
        guard let hint = catalog[category.rawValue]?.first(where: { $0.matches(lower) }) else {
            preconditionFailure("Missing diagnostic hint for \(category.rawValue)")
        }
        return hint.render(message)
    }

    private func matches(_ message: String) -> Bool {
        (prefixes?.contains(where: message.hasPrefix) ?? true)
            && (all?.allSatisfy { message.contains($0) } ?? true)
            && (any?.contains { message.contains($0) } ?? true)
    }

    private func render(_ message: String) -> String {
        switch field {
        case .declaredPermission:
            let permission = message.split(separator: " ").dropFirst().first.map(String.init) ?? "the permission"
            return text.replacingOccurrences(of: "{{permission}}", with: permission)
        case .requiredReadPermission:
            let permission = message.split(separator: " ").last.map(String.init) ?? "the required read permission"
            return text.replacingOccurrences(of: "{{permission}}", with: permission)
        case .viewBudget:
            let budget = LoomPluginBudget.initial
            return text.replacingOccurrences(of: "{{views}}", with: StudioCapabilities.allowedViews.joined(separator: ", "))
                .replacingOccurrences(of: "{{nodes}}", with: String(budget.nodes))
                .replacingOccurrences(of: "{{actions}}", with: String(budget.actions))
                .replacingOccurrences(of: "{{sources}}", with: String(budget.sources))
                .replacingOccurrences(of: "{{stateSlots}}", with: String(budget.stateSlots))
        case nil:
            return text
        }
    }
}
