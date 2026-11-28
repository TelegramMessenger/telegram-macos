import Foundation

public final class AIAssistantActivity {
    public enum State: String {
        case running
        case done
        case failed
        case stopped
    }

    struct Step: Equatable {
        let id: String
        var tool: String = ""
        let emoji: String
        var title: String
        var detail: String
        var progress: String = ""
        var fraction: Double?
        var finished: Bool
        let started: TimeInterval
        var ended: TimeInterval?
    }

    public static let maxDataBytes = 1000

    private let started: TimeInterval
    private var ended: TimeInterval?
    private(set) var steps: [Step] = []
    private var status: String?
    public private(set) var state: State = .running
    public var title: String?
    public var task: Int?
    private var handedOff = Set<String>()
    private var handOffPending = 0

    public init(started: TimeInterval = Date().timeIntervalSince1970, title: String? = nil, task: Int? = nil) {
        self.started = started
        self.title = title
        self.task = task
    }

    public var isEmpty: Bool {
        return steps.isEmpty
    }

    public var headline: String? {
        guard state == .running, let step = steps.last(where: { !$0.finished }) else {
            return nil
        }
        return step.progress.isEmpty ? step.title + "…" : step.title + " · " + step.progress
    }

    static let progressLimit = 80

    @discardableResult
    public func apply(_ progress: [String: Any], now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        switch progress["type"] as? String {
        case "tool":
            guard let id = progress["id"] as? String, !handedOff.contains(id) else {
                return false
            }
            let finished = (progress["status"] as? String) == "completed"
            if let index = steps.firstIndex(where: { $0.id == id }) {
                guard finished, !steps[index].finished else {
                    return false
                }
                steps[index].finished = true
                steps[index].ended = now
                return true
            }
            let tool = progress["tool"] as? String ?? ""
            if handOffPending > 0, AIAssistantActivity.handsOff(tool: tool) {
                handOffPending -= 1
                handedOff.insert(id)
                return false
            }
            let (emoji, title) = AIAssistantActivity.describe(tool: tool)
            var detail = (progress["label"] as? String ?? "").replacingOccurrences(of: "\n", with: " ")
            let bare = ["mcp__", "mcp_"].first(where: { tool.hasPrefix($0) }).map { String(tool.dropFirst($0.count)) } ?? tool
            if detail == tool || detail.lowercased() == title.lowercased() || detail.lowercased() == AIAssistantActivity.humanize(bare).lowercased() {
                detail = ""
            }
            steps.append(Step(id: id, tool: tool, emoji: (progress["emoji"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? emoji, title: title, detail: detail, finished: finished, started: now, ended: finished ? now : nil))
            return true
        case "tool_progress":
            guard let id = progress["id"] as? String, let index = steps.firstIndex(where: { $0.id == id }), !steps[index].finished else {
                return false
            }
            var step = steps[index]
            let text = (progress["text"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                step.progress = text.count > AIAssistantActivity.progressLimit ? String(text.prefix(AIAssistantActivity.progressLimit - 1)) + "…" : text
            }
            if let fraction = (progress["fraction"] as? NSNumber)?.doubleValue, fraction.isFinite {
                step.fraction = min(1, max(0, fraction))
            }
            if let title = (progress["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
                step.title = String(title.prefix(40))
            }
            guard step != steps[index] else {
                return false
            }
            steps[index] = step
            return true
        case "status":
            let reset = (progress["reset"] as? Bool) == true
            if reset {
                for index in steps.indices where !steps[index].finished {
                    steps[index].finished = true
                    steps[index].ended = now
                }
            }
            guard let text = progress["text"] as? String, text != status || reset else {
                return false
            }
            status = text
            return reset || !steps.isEmpty
        default:
            return false
        }
    }

    public static func handsOff(tool: String) -> Bool {
        return tool.hasSuffix("send_message") || tool.hasSuffix("send_file")
    }

    @discardableResult
    public func dropHandedOff(expectLater: Bool = false) -> Bool {
        guard state == .running else {
            return false
        }
        if let index = steps.lastIndex(where: { !$0.finished && AIAssistantActivity.handsOff(tool: $0.tool) }) {
            handedOff.insert(steps[index].id)
            steps.remove(at: index)
            return true
        }
        if expectLater {
            handOffPending += 1
        }
        return false
    }

    public func details(_ progress: [String: Any]) -> (key: String, input: String, output: String)? {
        guard progress["type"] as? String == "tool_io", let id = progress["id"] as? String, let step = steps.first(where: { $0.id == id }) else {
            return nil
        }
        return (AIAssistantActivity.key(started: step.started, title: step.title), progress["input"] as? String ?? "", progress["output"] as? String ?? "")
    }

    public static let storedInputLimit = 1000
    public static let storedOutputLimit = 2000
    public static let storedStepLimit = 24

    public static func storedIO(_ data: String, existing: [String: [String: String]]?, details: [String: (input: String, output: String)]) -> [String: [String: String]] {
        func clip(_ text: String, _ limit: Int) -> String {
            return text.count > limit ? String(text.prefix(limit)) + "\n…" : text
        }
        let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]
        let keys = (object?["steps"] as? [[String: Any]] ?? []).compactMap { step -> String? in
            guard let start = (step["a"] as? NSNumber)?.doubleValue, let title = step["t"] as? String else {
                return nil
            }
            return key(started: start, title: title)
        }
        var stored = existing ?? [:]
        for (key, io) in details where keys.contains(key) {
            stored[key] = ["i": clip(io.input, storedInputLimit), "o": clip(io.output, storedOutputLimit)]
        }
        let kept = Set(keys.filter { stored[$0] != nil }.suffix(storedStepLimit))
        return stored.filter { kept.contains($0.key) }
    }

    public static func details(stored: [String: [String: String]]?) -> [String: (input: String, output: String)] {
        var details: [String: (input: String, output: String)] = [:]
        for (key, io) in stored ?? [:] {
            details[key] = (io["i"] ?? "", io["o"] ?? "")
        }
        return details
    }

    public static func key(started: TimeInterval, title: String) -> String {
        return "\(Int(started))|\(String(title.prefix(28)))"
    }

    public func finish(_ state: State, now: TimeInterval = Date().timeIntervalSince1970) {
        self.state = state
        ended = now
        status = nil
        for index in steps.indices where !steps[index].finished {
            steps[index].finished = true
            steps[index].ended = now
        }
    }

    public var data: String {
        for (keep, detailLimit) in [(8, 60), (6, 40), (4, 24), (3, 0), (2, 0)] {
            let text = encode(keep: keep, detailLimit: detailLimit)
            if text.utf8.count <= AIAssistantActivity.maxDataBytes {
                return text
            }
        }
        return encode(keep: 1, detailLimit: 0)
    }

    private func encode(keep: Int, detailLimit: Int) -> String {
        let shown = steps.suffix(keep)
        var object: [String: Any] = [
            "v": 1,
            "state": state.rawValue,
            "start": Int(started),
            "total": steps.count,
            "done": steps.filter { $0.finished }.count,
            "steps": shown.map { step -> [String: Any] in
                var item: [String: Any] = ["e": String(step.emoji.prefix(2)), "t": String(step.title.prefix(28)), "s": step.finished ? 1 : 0, "a": Int(step.started)]
                if detailLimit > 0, !step.detail.isEmpty {
                    item["d"] = step.detail.count > detailLimit ? String(step.detail.prefix(detailLimit - 1)) + "…" : step.detail
                }
                if !step.finished, !step.progress.isEmpty {
                    let limit = max(24, detailLimit)
                    item["p"] = step.progress.count > limit ? String(step.progress.prefix(limit - 1)) + "…" : step.progress
                }
                if !step.finished, let fraction = step.fraction {
                    item["f"] = (fraction * 100).rounded() / 100
                }
                if let ended = step.ended {
                    item["b"] = Int(ended)
                }
                return item
            }
        ]
        if let ended {
            object["end"] = Int(ended)
        }
        if let title, !title.isEmpty {
            object["ti"] = String(title.prefix(40))
        }
        if let task {
            object["task"] = task
        }
        if let status, state == .running {
            object["note"] = String(status.prefix(60))
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: LocalAgentCompatibility.jsonWritingOptions) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    static let services: [String: (String, String)] = [
        "telegram": ("💬", "Telegram"),
        "mac": ("🖥", "Mac"),
        "secrets": ("🔑", "Secrets"),
        "tasks": ("⏳", "Background task"),
        "macmcp": ("🖥", "Mac"),
        "harness": ("⚙️", "Dictator"),
        "plugins": ("🧩", "Plugins"),
        "gmail": ("✉️", "Gmail"),
        "web": ("🌐", "Web"),
        "widgets": ("🧩", "Widget"),
        "phone": ("📞", "Phone")
    ]

    static let tools: [String: (String, String)] = [
        "mcp__phone__call": ("📞", "Calling"),
        "mcp__phone__hang_up": ("📞", "Hanging up"),
        "terminal": ("⌨️", "Terminal"),
        "process": ("⚙️", "Process"),
        "web_search": ("🔎", "Web search"),
        "web_extract": ("🌐", "Reading page"),
        "web_crawl": ("🌐", "Crawling site"),
        "read_file": ("📄", "Reading file"),
        "write_file": ("✍️", "Writing file"),
        "patch": ("🩹", "Editing file"),
        "search_files": ("🗂", "Searching files"),
        "execute_code": ("🐍", "Running code"),
        "memory": ("🧠", "Memory"),
        "todo": ("📋", "Planning"),
        "delegate_task": ("🤝", "Subagent"),
        "vision_analyze": ("👁", "Looking at image"),
        "image_generate": ("🎨", "Generating image"),
        "text_to_speech": ("🔊", "Speech"),
        "session_search": ("🕘", "Past sessions"),
        "clarify": ("❓", "Question"),
        "send_widget": ("🧩", "Sending widget"),
        "claude_code": ("✳️", "Claude Code"),
        "claude_code_status": ("✳️", "Claude Code"),
        "claude_code_stop": ("✳️", "Stopping Claude Code"),
        "render_on_mac": ("🎬", "Render on Mac"),
        "mac_render_status": ("🎬", "Render on Mac"),
        "call_mac_tool": ("🖥", "Mac app"),
        "list_mac_tools": ("🖥", "Mac apps"),
        "get_mac_file": ("📥", "File from Mac")
    ]

    static func describe(tool: String) -> (String, String) {
        if let known = tools[tool] {
            return known
        }
        if tool.hasPrefix("browser_") {
            return ("🌐", "Browser · " + humanize(String(tool.dropFirst(8))))
        }
        if tool.hasPrefix("skill") {
            return ("📚", "Skills")
        }
        for prefix in ["mcp__", "mcp_"] where tool.hasPrefix(prefix) {
            let rest = String(tool.dropFirst(prefix.count))
            for (service, info) in services {
                for separator in ["__", "_"] where rest.hasPrefix(service + separator) {
                    let name = String(rest.dropFirst(service.count + separator.count))
                    if let known = tools[name] {
                        return known
                    }
                    return (info.0, info.1 + " · " + humanize(name))
                }
            }
            return ("🔌", humanize(rest))
        }
        return ("🛠", humanize(tool))
    }

    static func humanize(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        guard let first = words.first else {
            return name
        }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }
}
