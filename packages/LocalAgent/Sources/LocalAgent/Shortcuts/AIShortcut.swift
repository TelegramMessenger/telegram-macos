import Foundation
import Localization

public struct AIShortcut: Codable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var icon: String
    public var iconFileId: Int64?
    public var script: String
    public var created: Int32
    public var updated: Int32

    public init(id: String = UUID().uuidString.lowercased(), title: String, icon: String = "", script: String, created: Int32 = Int32(Date().timeIntervalSince1970), updated: Int32? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
        self.script = script
        self.created = created
        self.updated = updated ?? created
    }

    public var displayIcon: String {
        let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "⚡️" : trimmed
    }
}

public enum AIShortcutStep: Equatable {
    case ask(String)
    case write(String)
    case run(action: String, params: String)
    case send(String)
    case input(name: String, prompt: String)
    case confirm(String)
    case say(String)
    case set(name: String, value: String)
    case require(String)

    public var keyword: String {
        switch self {
        case .ask: return "ask"
        case .write: return "write"
        case .run: return "run"
        case .send: return "send"
        case .input: return "input"
        case .confirm: return "confirm"
        case .say: return "say"
        case .set: return "set"
        case .require: return "require"
        }
    }

    public var usesAgent: Bool {
        if case .ask = self {
            return true
        }
        return false
    }

    public var usesModel: Bool {
        switch self {
        case .ask, .write:
            return true
        default:
            return false
        }
    }
}

public struct AIShortcutLine: Equatable {
    public let number: Int
    public let step: AIShortcutStep
    public let output: String?
}

public struct AIShortcutScriptError: Error, Equatable, CustomStringConvertible {
    public let line: Int
    public let message: String

    public var description: String {
        return strings().aiShortcutLineOther(line, message)
    }
}

public enum AIShortcutScript {
    public static let builtinVariables: Set<String> = ["chat", "chat_id", "result", "date", "time"]
    public static let maxSteps = 40
    public static let keywords = ["ask", "write", "run", "send", "input", "confirm", "say", "set", "require"]

    public static let reference = """
    One step per line, `keyword: text`. Lines starting with # are notes.
    ask: <prompt>                 the agent answers with all its tools; slower, costs the most tokens
    write: <prompt with {{data}}> one fast model call on the data you pass, no tools; use it after run steps
    run: <action> {json params}   a Telegram action, runs instantly without the agent
    send: <text>                  sends text to the chat this shortcut runs for (asks first)
    input: <name> | <question>    asks the user for a value, saved as {{name}}
    confirm: <question>           stops unless the user agrees
    say: <text>                   shows a note in the assistant chat, no tokens
    set: <name> = <value>         saves a value as {{name}}
    require: <message>            stops with this message when the last result is empty
    Add `-> name` at the end of ask, write or run to keep its result as {{name}}.
    Variables: {{chat}} {{chat_id}} {{result}} (the last step's result) {{date}} {{time}} and your own.
    """

    public static func parse(_ script: String) -> Result<[AIShortcutLine], AIShortcutScriptError> {
        var lines: [AIShortcutLine] = []
        var defined = builtinVariables
        for (index, raw) in script.components(separatedBy: .newlines).enumerated() {
            let number = index + 1
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") {
                continue
            }
            guard let colon = text.firstIndex(of: ":") else {
                return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutExpectedStep))
            }
            let keyword = text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var argument = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var output: String?
            if ["ask", "write", "run"].contains(keyword), let arrow = argument.range(of: "->", options: .backwards) {
                let name = argument[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
                if isName(name) {
                    output = name
                    argument = argument[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
                }
            }
            let step: AIShortcutStep
            switch keyword {
            case "ask":
                guard !argument.isEmpty else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutAskNeedsPrompt))
                }
                step = .ask(argument)
            case "write":
                guard !argument.isEmpty else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutWriteNeedsPrompt))
                }
                step = .write(argument)
            case "run":
                let parts = argument.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                guard let action = parts.first.map(String.init), isName(action) else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutRunNeedsAction))
                }
                let params = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : "{}"
                guard let data = params.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutInvalidParameters(action)))
                }
                step = .run(action: action, params: params)
            case "send":
                guard !argument.isEmpty else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutSendNeedsText))
                }
                step = .send(argument)
            case "input":
                let parts = argument.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard let name = parts.first, isName(name) else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutInputNeedsName))
                }
                step = .input(name: name, prompt: parts.count > 1 && !parts[1].isEmpty ? parts[1] : name)
                defined.insert(name)
            case "confirm":
                step = .confirm(argument.isEmpty ? strings().aiShortcutContinue : argument)
            case "say":
                guard !argument.isEmpty else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutSayNeedsText))
                }
                step = .say(argument)
            case "set":
                let parts = argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, isName(parts[0]) else {
                    return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutSetNeedsValue))
                }
                step = .set(name: parts[0], value: parts[1])
            case "require":
                step = .require(argument.isEmpty ? strings().aiShortcutNothingToWorkWith : argument)
            default:
                return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutUnknownStep(keyword, keywords.joined(separator: ", "))))
            }
            for name in variables(in: text) where !defined.contains(name) {
                return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutUndefinedVariable(name)))
            }
            if case let .set(name, _) = step {
                defined.insert(name)
            }
            if let output {
                defined.insert(output)
            }
            lines.append(AIShortcutLine(number: number, step: step, output: output))
            if lines.count > maxSteps {
                return .failure(AIShortcutScriptError(line: number, message: strings().aiShortcutMaximumStepsOther(maxSteps)))
            }
        }
        guard !lines.isEmpty else {
            return .failure(AIShortcutScriptError(line: 1, message: strings().aiShortcutAddStep))
        }
        return .success(lines)
    }

    public static func check(_ script: String, tools: [LocalAgentTool]) -> AIShortcutScriptError? {
        let lines: [AIShortcutLine]
        switch parse(script) {
        case let .failure(error):
            return error
        case let .success(value):
            lines = value
        }
        let byName = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for line in lines {
            guard case let .run(action, params) = line.step else {
                continue
            }
            guard let tool = byName[LocalAgentActionDispatcher.actionName(action)] else {
                return AIShortcutScriptError(line: line.number, message: strings().aiShortcutUnknownAction(action))
            }
            let object = (params.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            if let unknown = object.keys.sorted().first(where: { !tool.parameters.contains($0) }) {
                return AIShortcutScriptError(line: line.number, message: strings().aiShortcutUnknownParameter(action, unknown, tool.signature))
            }
            if let missing = tool.required.first(where: { object[$0] == nil }) {
                return AIShortcutScriptError(line: line.number, message: strings().aiShortcutMissingParameter(action, missing, tool.signature))
            }
        }
        return nil
    }

    public static func usesAgent(_ script: String) -> Bool {
        guard case let .success(lines) = parse(script) else {
            return true
        }
        return lines.contains { $0.step.usesAgent }
    }

    public static func usesModel(_ script: String) -> Bool {
        guard case let .success(lines) = parse(script) else {
            return true
        }
        return lines.contains { $0.step.usesModel }
    }

    public static func summary(_ script: String, inChat: Bool) -> String {
        var parts: [String] = []
        if case let .success(lines) = parse(script) {
            parts.append(strings().aiShortcutStepsOther(lines.count))
        }
        if !usesModel(script) {
            parts.append(strings().aiShortcutNoAI)
        } else if !usesAgent(script) {
            parts.append(strings().aiShortcutFast)
        }
        if inChat {
            parts.append(strings().aiShortcutInThisChat)
        }
        return parts.joined(separator: " · ")
    }

    public static func needsChat(_ script: String) -> Bool {
        if script.contains("{{chat}}") || script.contains("{{chat_id}}") {
            return true
        }
        guard case let .success(lines) = parse(script) else {
            return false
        }
        return lines.contains { if case .send = $0.step { return true } else { return false } }
    }

    public static func variables(in text: String) -> [String] {
        var names: [String] = []
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            guard let close = rest[open.upperBound...].range(of: "}}") else {
                break
            }
            let name = rest[open.upperBound ..< close.lowerBound].trimmingCharacters(in: .whitespaces)
            if isName(name) {
                names.append(name)
            }
            rest = rest[close.upperBound...]
        }
        return names
    }

    public static func interpolate(_ text: String, _ values: [String: String]) -> String {
        var result = ""
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            guard let close = rest[open.upperBound...].range(of: "}}") else {
                break
            }
            result += rest[..<open.lowerBound]
            let name = rest[open.upperBound ..< close.lowerBound].trimmingCharacters(in: .whitespaces)
            result += values[name] ?? ""
            rest = rest[close.upperBound...]
        }
        return result + rest
    }

    public static func interpolate(json: String, _ values: [String: String]) -> [String: Any]? {
        guard let data = json.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return object.mapValues { interpolate(value: $0, values) }
    }

    private static func interpolate(value: Any, _ values: [String: String]) -> Any {
        switch value {
        case let text as String:
            let names = variables(in: text)
            if names.count == 1, text.trimmingCharacters(in: .whitespaces) == "{{\(names[0])}}", let raw = values[names[0]] {
                if let number = Int64(raw) {
                    return number
                }
                return raw
            }
            return interpolate(text, values)
        case let array as [Any]:
            return array.map { interpolate(value: $0, values) }
        case let object as [String: Any]:
            return object.mapValues { interpolate(value: $0, values) }
        default:
            return value
        }
    }

    static func isName(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, CharacterSet.letters.contains(first) || first == "_" else {
            return false
        }
        return text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" } && text.count <= 40
    }
}
