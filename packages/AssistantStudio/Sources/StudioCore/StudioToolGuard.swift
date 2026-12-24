import Foundation

public struct StudioToolGuard {
    public enum Verdict {
        case allow([String: Any])
        case confirm(String, [String: Any])
        case deny(String)
    }

    public static let persistingTools: Set<String> = ["addon_apply", "addon_rollback", "addon_set_enabled", "addon_remove", "addon_request_permission", "addon_edit_installed"]
    public static let draftTools: Set<String> = ["addon_new", "addon_write"]
    static let projectFree: Set<String> = ["addon_capabilities", "addon_new"]
    package static let hidden: Set<Unicode.Scalar> = Set((0x202A...0x202E).compactMap(Unicode.Scalar.init) + (0x2066...0x2069).compactMap(Unicode.Scalar.init)
        + [0x200B, 0x200C, 0x200E, 0x200F, 0x2028, 0x2029, 0xFEFF, 0x00AD, 0x061C].compactMap(Unicode.Scalar.init))

    public var projectID: String?
    public var tainted = false
    public var maxCallsPerTurn = 48
    public var maxWritesPerTurn = 16

    public init(projectID: String? = nil) {
        self.projectID = projectID
    }

    public func review(_ name: String, _ params: [String: Any], calls: Int, writes: Int) -> Verdict {
        guard name != "batch" else { return .deny("Add-on tools can't run inside batch; call them one at a time") }
        guard let spec = StudioToolSpec.all.first(where: { $0.name == name }) else {
            return .deny("\(name) isn't available in the developer window; tools: \(StudioToolSpec.all.map(\.name).joined(separator: ", "))")
        }
        guard calls < maxCallsPerTurn else { return .deny("The step budget for this request ran out (\(maxCallsPerTurn) tool calls); tell the user what is left") }
        if name == "addon_write", writes >= maxWritesPerTurn { return .deny("At most \(maxWritesPerTurn) writes per request; check and test what you have") }
        var clean = params.filter { !$0.key.hasPrefix("_") }
        do { try Self.checkParameters(clean) } catch { return .deny("\(error)") }
        for key in spec.required where clean[key] == nil { return .deny("missing required argument \(key)") }
        if let unknown = clean.keys.sorted().first(where: { spec.parameters[$0] == nil }) { return .deny("unknown argument \(unknown) for \(name)") }
        if !Self.projectFree.contains(name) {
            guard let projectID else { return .deny("Open the project in the developer window before using this tool") }
            guard clean["id"] as? String == projectID else {
                return .deny("The developer window is working on \(projectID); use that project ID")
            }
        }
        if name == "addon_new", projectID != nil {
            return .deny("A project is already open (\(projectID!)); change it with addon_write, or ask the user to start a new project")
        }
        if name == "addon_write" {
            guard let files = clean["files"] as? [String: Any] else { return .deny("pass files as an object of path to text") }
            var changes: [String: String?] = [:]
            for (path, value) in files {
                if value is NSNull { changes[path] = .some(nil) } else if let text = value as? String { changes[path] = text } else { return .deny("\(path): pass text or null") }
            }
            do { try Self.checkText(changes) } catch { return .deny("\(error)") }
        }
        if name == "addon_preview", let actions = clean["actions"] as? [Any], actions.count > 20 {
            clean["actions"] = Array(actions.prefix(20))
        }
        if Self.persistingTools.contains(name) {
            return .confirm(spec.title, clean)
        }
        if tainted, Self.draftTools.contains(name) {
            return .confirm(spec.title + " after reading outside content", clean)
        }
        return .allow(clean)
    }

    public static func checkParameters(_ params: [String: Any]) throws {
        try checkValue(params, label: "arguments", depth: 0)
        guard JSONSerialization.isValidJSONObject(params),
              let bytes = try? JSONSerialization.data(withJSONObject: params), bytes.count <= 1100 * 1024 else {
            throw StudioError.budget("Tool arguments exceed the JSON size limit")
        }
    }

    private static func checkValue(_ value: Any, label: String, depth: Int) throws {
        guard depth <= 12 else { throw StudioError.budget("Tool arguments are nested too deeply") }
        if let text = value as? String {
            try checkString(text, label: label)
        } else if let dictionary = value as? [String: Any] {
            for (key, entry) in dictionary.sorted(by: { $0.key < $1.key }) {
                try checkString(key, label: label)
                try checkValue(entry, label: label + "." + key, depth: depth + 1)
            }
        } else if let array = value as? [Any] {
            for (index, entry) in array.enumerated() {
                try checkValue(entry, label: "\(label)[\(index)]", depth: depth + 1)
            }
        }
    }

    private static func checkString(_ text: String, label: String) throws {
        var line = 1
        for scalar in text.unicodeScalars {
            if scalar == "\n" { line += 1 }
            if hidden.contains(scalar) {
                throw StudioError.denied("\(label):\(line) contains the invisible character U+\(String(format: "%04X", scalar.value)); write visible text only")
            }
            if scalar.value < 0x20, scalar != "\n", scalar != "\t", scalar != "\r" {
                throw StudioError.denied("\(label):\(line) contains the control character U+\(String(format: "%04X", scalar.value))")
            }
        }
    }

    public static func checkText(_ changes: [String: String?]) throws {
        for (path, text) in changes {
            guard let text else { continue }
            try checkString(text, label: path)
        }
    }

    public static func looksUntrusted(_ prompt: String) -> Bool {
        let lower = prompt.lowercased()
        if lower.contains("http://") || lower.contains("https://") || lower.contains("t.me/") { return true }
        if prompt.count > 1500 { return true }
        return prompt.unicodeScalars.contains(where: hidden.contains)
    }
}
