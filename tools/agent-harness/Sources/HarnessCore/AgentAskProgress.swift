import Foundation

final class AgentAskProgress {
    static let titleRetry: TimeInterval = 0.5

    private let tools: Set<String>
    private let title: String
    private let prefix: String
    private let lock = NSLock()
    private var reported = false
    private var ended = false

    init(tool: String, agent: String, title: String? = nil, prefixed: Bool = false) {
        tools = [tool]
        self.title = title ?? AgentAskProgress.title(agent)
        prefix = prefixed ? agent + ": " : ""
    }

    static func title(_ agent: String) -> String {
        return CoreL10n.tr("agentAskProgress.asking") + String(agent.prefix(30)) //TODOLANG
    }

    static func line(_ event: [String: Any]) -> String? {
        switch event["type"] as? String {
        case "tool":
            guard event["status"] as? String != "completed" else {
                return nil
            }
            let label = (event["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tool = event["tool"] as? String ?? ""
            let bare = tool.components(separatedBy: "__").last ?? tool
            let text = label.isEmpty ? bare.replacingOccurrences(of: "_", with: " ") : label
            guard !text.isEmpty else {
                return nil
            }
            let emoji = (event["emoji"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            return emoji.isEmpty || text.hasPrefix(emoji) ? text : emoji + " " + text
        case "status", "tool_progress":
            let text = (event["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        default:
            return nil
        }
    }

    func begin() {
        ToolProgress.report(tools, ToolProgressUpdate(text: "", title: title))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + AgentAskProgress.titleRetry) { [self] in
            lock.lock()
            let quiet = !reported && !ended
            lock.unlock()
            if quiet {
                ToolProgress.report(tools, ToolProgressUpdate(text: "", title: title))
            }
        }
    }

    func note(_ event: [String: Any]) {
        guard let line = AgentAskProgress.line(event) else {
            return
        }
        lock.lock()
        reported = true
        lock.unlock()
        ToolProgress.report(tools, ToolProgressUpdate(text: prefix + line, title: title))
    }

    func end() {
        lock.lock()
        ended = true
        lock.unlock()
    }
}
