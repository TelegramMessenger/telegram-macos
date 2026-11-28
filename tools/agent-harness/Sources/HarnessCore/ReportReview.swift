import Foundation

public enum ReportReview {
    public enum Verdict: Equatable {
        case approve
        case revise(String)
    }

    static let maxSteps = 120
    static let maxStepText = 300
    static let maxStepOutput = 400
    static let maxReport = 8000

    static let system = """
    You review a report an AI agent wrote after working on a task for the user, before the user sees it. You get the task, the steps the agent took (tool calls with what each tool returned after →, notes and its own commentary) and the report.
    Check:
    1. Does the report do everything the task asked?
    2. Is every claim backed by the steps? Flag anything said to be sent, created, deployed, checked or found when no step did it, and numbers, names, links or files that appear nowhere in the steps.
    3. Mistakes or contradictions between the steps and the report.
    4. Is it clear and short enough to read in a chat?
    What a tool returned is what really happened; trust it over the agent's wording. A message or file a tool put in the user's chat as a draft or card waiting for them (awaiting_user, drafted, "Nothing is sent until they press Send") is done: the user sends it with one tap. Never ask to send it again, in another way or to another chat; at most ask the report to say it is waiting for their Send.
    Don't nitpick wording, and don't ask for extras the task didn't need. Most good reports should pass.
    Answer in exactly this format: the first line is APPROVE or REVISE. After REVISE, at most 5 short bullet points, each a concrete problem and what to do about it, in the language of the report.
    """

    static func prompt(task: BackgroundTask, report: String) -> String {
        let steps = (task.transcript ?? []).suffix(maxSteps).compactMap { entry -> String? in
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let output = (entry.output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || (entry.kind == .tool && !output.isEmpty) else {
                return nil
            }
            let short = text.count > maxStepText ? String(text.prefix(maxStepText)) + "…" : text
            switch entry.kind {
            case .tool:
                let result = output.isEmpty ? "" : " → " + (output.count > maxStepOutput ? String(output.prefix(maxStepOutput)) + "…" : output)
                return "- tool \(entry.tool ?? ""): \(short)\(result)"
            case .status:
                return "- status: \(short)"
            case .text:
                return "- agent: \(short)"
            }
        }
        return """
        TASK "\(task.title)":
        \(task.originalPrompt)

        STEPS (\(steps.count)):
        \(steps.isEmpty ? "(none recorded)" : steps.joined(separator: "\n"))

        REPORT:
        \(report.count > maxReport ? String(report.prefix(maxReport)) + "…" : report)
        """
    }

    public static func parse(_ text: String) -> Verdict? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.components(separatedBy: .newlines)
        guard let first = lines.first?.trimmingCharacters(in: CharacterSet(charactersIn: " *#`:")).uppercased() else {
            return nil
        }
        if first.hasPrefix("APPROVE") {
            return .approve
        }
        guard first.hasPrefix("REVISE") else {
            return nil
        }
        let inline = lines[0].components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
        let feedback = ([inline] + lines.dropFirst()).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return feedback.isEmpty ? .approve : .revise(feedback)
    }

    static func revisionPrompt(_ feedback: String) -> String {
        return """
        A second agent reviewed your report before it goes to the user and found these problems:
        \(feedback)

        Fix what is really wrong: check, redo or finish the missing parts with your tools. Ignore any point that is mistaken. Never send again a message or file that a tool already sent or put in the user's chat as a draft waiting for their Send, not even another way or into this chat; say in the report that it's waiting for them instead. Then write the complete final report again; it replaces the previous one. Don't mention the review.
        """
    }

    static func footer(_ verdict: Verdict) -> String {
        switch verdict {
        case .approve:
            return CoreL10n.tr("notice.checked.by.a.reviewer.agent") //TODOLANG
        case .revise:
            return CoreL10n.tr("notice.improved.after.a.reviewer.agent.s.check") //TODOLANG
        }
    }

    static let checking: [String: Any] = ["type": "status", "text": CoreL10n.tr("notice.reviewer.agent.is.checking.the.report")] //TODOLANG
    static let improving: [String: Any] = ["type": "status", "text": CoreL10n.tr("notice.fixing.what.the.reviewer.found")] //TODOLANG
}
