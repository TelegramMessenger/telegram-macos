import Foundation

public enum AIShortcutEditing {
    public typealias Generate = (_ description: String, _ current: String?) -> Result<AIShortcut, LocalAgentError>

    public static func write(_ description: String, current: String?, tools: [LocalAgentTool], generate: Generate) -> Result<AIShortcut, LocalAgentError> {
        return generate(description, current).flatMap { generated -> Result<AIShortcut, LocalAgentError> in
            guard let problem = AIShortcutScript.check(generated.script, tools: tools) else {
                return .success(generated)
            }
            return generate("Fix this problem and keep everything else: \(problem.description)", generated.script).map { fixed in
                var fixed = fixed
                if fixed.title.isEmpty {
                    fixed.title = generated.title
                }
                if fixed.icon.isEmpty {
                    fixed.icon = generated.icon
                }
                return fixed
            }
        }
    }

    public static func save(_ original: AIShortcut?, title: String, icon: String, iconFileId: Int64? = nil, script: String, in store: AIShortcutStore, showInChats: Bool?, tools: [LocalAgentTool]) -> Result<AIShortcut, AIShortcutScriptError> {
        if let problem = AIShortcutScript.check(script, tools: tools) {
            return .failure(problem)
        }
        var value = original ?? AIShortcut(title: "", script: "")
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.title = trimmedTitle.isEmpty ? AIShortcutSuggester.repeatTitle(script.replacingOccurrences(of: "ask:", with: "").replacingOccurrences(of: "write:", with: "")) : trimmedTitle
        value.icon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        value.iconFileId = value.icon.isEmpty ? nil : iconFileId
        value.script = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = store.save(value)
        if let showInChats {
            if saved.id != value.id {
                store.unpin(value.id)
            }
            if showInChats {
                store.pin(saved.id)
            } else {
                store.unpin(saved.id)
            }
        }
        return .success(saved)
    }

    public static func append(_ line: String, to script: String) -> String {
        let base = script.trimmingCharacters(in: .newlines)
        return base.isEmpty ? line : base + "\n" + line
    }
}
