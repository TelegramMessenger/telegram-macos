import Foundation
import Localization

public struct AIAssistantPlan: Equatable {
    public let title: String
    public let steps: [String]
    public let note: String

    public init(title: String, steps: [String], note: String = "") {
        self.title = title
        self.steps = steps
        self.note = note
    }

    public static let maxSteps = 30
    public static let maxStepLength = 300
    public static let maxNoteLength = 600
    public static let defaultTitle = strings().aiAssistantPlanDefaultTitle

    public static func parse(_ reply: String) -> AIAssistantPlan? {
        guard let open = reply.range(of: "```plan", options: .caseInsensitive) else {
            return nil
        }
        let afterOpen = reply[open.upperBound...]
        let bodyStart = afterOpen.firstIndex(of: "\n").map { afterOpen.index(after: $0) } ?? afterOpen.endIndex
        let rest = reply[bodyStart...]
        let close = rest.range(of: "```")
        let body = close.map { rest[..<$0.lowerBound] } ?? rest
        let outside = [String(reply[..<open.lowerBound]), close.map { String(rest[$0.upperBound...]) } ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        var title: String?
        var steps: [String] = []
        for rawLine in body.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else {
                continue
            }
            if title == nil, steps.isEmpty, let value = AIAssistantPlan.titleValue(line) {
                title = value
                continue
            }
            if let step = AIAssistantPlan.stepValue(line) {
                steps.append(step)
            } else if let last = steps.indices.last {
                steps[last] += " " + line
            } else if title == nil {
                title = line
            }
        }
        steps = steps.map { AIAssistantPlan.clip($0, AIAssistantPlan.maxStepLength) }.filter { !$0.isEmpty }
        guard !steps.isEmpty else {
            return nil
        }
        let note = AIAssistantPlan.clip(outside.trimmingCharacters(in: .whitespacesAndNewlines), AIAssistantPlan.maxNoteLength)
        return AIAssistantPlan(title: AIAssistantPlan.clip(title ?? AIAssistantPlan.defaultTitle, 120), steps: Array(steps.prefix(AIAssistantPlan.maxSteps)), note: note)
    }

    private static func titleValue(_ line: String) -> String? {
        for prefix in ["title:", "# ", "## "] where line.lowercased().hasPrefix(prefix) {
            let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    private static func stepValue(_ line: String) -> String? {
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber {
            index = line.index(after: index)
        }
        if index > line.startIndex, index < line.endIndex, line[index] == "." || line[index] == ")" {
            return line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
        }
        for bullet in ["- ", "* ", "• "] where line.hasPrefix(bullet) {
            return line.dropFirst(bullet.count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
    }

    public var text: String {
        return ([title] + steps.enumerated().map { "\($0.offset + 1). \($0.element)" }).joined(separator: "\n")
    }

    public var runPrompt: String {
        return "[The user approved this plan. Carry it out now, step by step, and say what you did. If a step turns out different from the plan, say so before going further.]\n\n" + text
    }

    public static func editText(_ plan: AIAssistantPlan) -> String {
        return L10n.aiAssistantPlanChangePlanPrefix + plan.text + "\n\n"
    }

    public static let commandName = "plan"

    public static func command(_ text: String) -> (task: String, matched: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "/" + commandName
        guard trimmed.lowercased().hasPrefix(prefix) else {
            return (trimmed, false)
        }
        let rest = trimmed.dropFirst(prefix.count)
        guard rest.isEmpty || rest.first?.isWhitespace == true else {
            return (trimmed, false)
        }
        return (rest.trimmingCharacters(in: .whitespacesAndNewlines), true)
    }
}

public enum AIAssistantPlanning {
    private static let lock = NSLock()
    private static var chats: [String: Int] = [:]

    public static let refusal = L10n.aiAssistantPlanExecutionRefusal

    public static func begin(_ chat: String) {
        lock.lock()
        chats[chat, default: 0] += 1
        lock.unlock()
    }

    public static func end(_ chat: String) {
        lock.lock()
        if let count = chats[chat], count > 1 {
            chats[chat] = count - 1
        } else {
            chats.removeValue(forKey: chat)
        }
        lock.unlock()
    }

    public static func isPlanning(_ chat: String?) -> Bool {
        guard let chat else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return chats[chat] != nil
    }

    public static func changesState(_ action: String) -> Bool {
        return LocalAgentActionDispatcher.postingActions[action] != nil || LocalAgentPermissions.isWrite(action)
    }

    public static func refusal(action: String, chat: String?) -> LocalAgentActionError? {
        guard isPlanning(chat), changesState(action) else {
            return nil
        }
        return .failed(refusal)
    }
}
