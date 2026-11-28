import Foundation

enum PlanMode {
    static let command = (command: "plan", description: CoreL10n.tr("plan.command.description")) //TODOLANG

    static func task(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "/" + command.command
        guard trimmed.lowercased().hasPrefix(prefix) else {
            return nil
        }
        let rest = trimmed.dropFirst(prefix.count)
        guard rest.first?.isWhitespace == true else {
            return nil
        }
        let task = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return task.isEmpty ? nil : task
    }

    static let instructions = """
    [Plan mode: the user wants a plan first, not the work. Look things up only with read-only steps (read chats, messages, files, the web). Don't send, edit, delete, create, install, schedule or change anything in Telegram, in your VM or on the Mac; Telegram refuses changing actions during this turn. Then answer with at most a short note and the plan in exactly this format:
    ```plan
    Title: <short title>
    1. <first step>
    2. <next step>
    ```
    Keep steps concrete: what, where and with which tool, at most 12. If something important is unclear, ask about it in the note instead of guessing. The user approves with Run Plan, and only then you do the work.]
    """

    static func prompt(_ text: String) -> String {
        return instructions + "\n\n" + text
    }
}
