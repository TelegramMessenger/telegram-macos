import Foundation

public struct PluginCommand: Equatable {
    public var name: String
    public var prompt: String

    public init(name: String, prompt: String) {
        self.name = name
        self.prompt = prompt
    }

    public func expand(_ arguments: String) -> String {
        let trimmed = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.contains("{args}") {
            return prompt.replacingOccurrences(of: "{args}", with: trimmed)
        }
        return trimmed.isEmpty ? prompt : "\(prompt)\n\n\(trimmed)"
    }
}

public struct PluginManifest: Equatable {
    public enum Kind: String {
        case vm
        case mcp
    }

    public var id: String
    public var name: String
    public var summary: String
    public var kind: Kind
    public var secrets: [HarnessIntegration.Secret]
    public var command: [String]
    public var setup: String
    public var guide: String
    public var commands: [PluginCommand] = []

    public init(id: String, name: String, summary: String, kind: Kind = .vm, secrets: [HarnessIntegration.Secret] = [], command: [String] = [], setup: String = "", guide: String) {
        self.id = id
        self.name = name
        self.summary = summary
        self.kind = kind
        self.secrets = secrets
        self.command = command
        self.setup = setup
        self.guide = guide
    }

    public static let setupFenceInfo = "bash setup"

    public static func parse(_ text: String) -> Result<PluginManifest, HarnessFailure> {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return .failure(HarnessFailure("a plugin file starts with front matter between --- lines: id, name, summary"))
        }
        var fields: [String: String] = [:]
        var secrets: [HarnessIntegration.Secret] = []
        var commands: [PluginCommand] = []
        var section: String?
        for line in lines[1 ..< end] where !line.trimmingCharacters(in: .whitespaces).isEmpty && !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            let indented = line.first == " " || line.first == "\t"
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let item = trimmed.hasPrefix("- ") ? String(trimmed.dropFirst(2)) : trimmed
            guard let colon = item.firstIndex(of: ":") else {
                return .failure(HarnessFailure("front matter line \"\(trimmed)\" needs key: value"))
            }
            let key = item[..<colon].trimmingCharacters(in: .whitespaces)
            let value = unquote(item[item.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            if indented, section == "secrets" {
                secrets.append(HarnessIntegration.Secret(name: key, reason: value))
            } else if indented, section == "commands" {
                let name = key.hasPrefix("/") ? String(key.dropFirst()).lowercased() : key.lowercased()
                guard name.range(of: "^[a-z][a-z0-9_]{1,31}$", options: .regularExpression) != nil else {
                    return .failure(HarnessFailure("command \(key) must be lowercase letters, digits and _, like weather"))
                }
                guard !ClientServer.commands.contains(where: { $0.names.contains(name) }) else {
                    return .failure(HarnessFailure("/\(name) is a built-in command; pick another name"))
                }
                guard !value.isEmpty else {
                    return .failure(HarnessFailure("command \(name) needs a prompt, e.g. \(name): Show the forecast for {args}"))
                }
                commands.append(PluginCommand(name: name, prompt: value))
            } else if indented {
                return .failure(HarnessFailure("unexpected nested key \(key)"))
            } else if value.isEmpty {
                section = key
            } else {
                section = nil
                fields[key] = value
            }
        }
        let body = lines[(end + 1)...].joined(separator: "\n")
        let (guide, setup) = extractSetup(body)
        guard let id = fields["id"]?.lowercased(), Integrations.validId(id) else {
            return .failure(HarnessFailure("id must be lowercase letters, digits and '-', up to 32 characters"))
        }
        guard let name = fields["name"], !name.isEmpty else {
            return .failure(HarnessFailure("name is required"))
        }
        guard let kind = Kind(rawValue: fields["kind"] ?? "vm") else {
            return .failure(HarnessFailure("kind must be vm or mcp"))
        }
        if let bad = secrets.first(where: { !Integrations.validSecretName($0.name) }) {
            return .failure(HarnessFailure("secret \(bad.name) must be an environment variable name like API_KEY"))
        }
        let command = PluginManifest.split(fields["command"] ?? "")
        if kind == .mcp && command.isEmpty {
            return .failure(HarnessFailure("an mcp plugin needs command: the program and arguments that start the server on the Mac"))
        }
        if kind == .vm && guide.isEmpty {
            return .failure(HarnessFailure("the guide is required: explain how to use the plugin below the front matter"))
        }
        var manifest = PluginManifest(id: id, name: name, summary: fields["summary"] ?? "", kind: kind, secrets: secrets, command: command, setup: setup, guide: guide)
        manifest.commands = commands
        return .success(manifest)
    }

    public var markdown: String {
        var lines = ["---", "id: \(id)", "name: \(name)", "summary: \(summary)"]
        if kind != .vm {
            lines.append("kind: \(kind.rawValue)")
        }
        if !command.isEmpty {
            lines.append("command: \(command.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " "))")
        }
        if !secrets.isEmpty {
            lines.append("secrets:")
            lines += secrets.map { "  \($0.name): \($0.reason)" }
        }
        if !commands.isEmpty {
            lines.append("commands:")
            lines += commands.map { "  \($0.name): \($0.prompt)" }
        }
        lines.append("---")
        var text = lines.joined(separator: "\n") + "\n\n" + guide.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        if !setup.isEmpty {
            let fence = setup.contains("```") ? "````" : "```"
            text += "\n## Setup\n\n\(fence)\(PluginManifest.setupFenceInfo)\n\(setup.trimmingCharacters(in: .newlines))\n\(fence)\n"
        }
        return text
    }

    public var integration: HarnessIntegration? {
        guard kind == .vm else {
            return nil
        }
        return HarnessIntegration(id: id, name: name, summary: summary, secrets: secrets, setup: setup, guide: guide, custom: false)
    }

    public var mcpServer: MacMCPServer? {
        guard kind == .mcp, let program = command.first else {
            return nil
        }
        return MacMCPServer(id: id, name: name, command: program, args: Array(command.dropFirst()), secrets: secrets.map(\.name), setupHint: guide)
    }

    static func extractSetup(_ body: String) -> (guide: String, setup: String) {
        var lines = body.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let fence = trimmed.prefix { $0 == "`" }
            return fence.count >= 3 && trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces) == setupFenceInfo
        }) else {
            return (body.trimmingCharacters(in: .whitespacesAndNewlines), "")
        }
        let fence = String(lines[start].trimmingCharacters(in: .whitespaces).prefix { $0 == "`" })
        let end = lines[(start + 1)...].firstIndex { $0.trimmingCharacters(in: .whitespaces) == fence } ?? lines.count
        let setup = lines[(start + 1) ..< end].joined(separator: "\n")
        lines.removeSubrange(start ..< min(end + 1, lines.count))
        var heading = start - 1
        while heading >= 0 && lines[heading].trimmingCharacters(in: .whitespaces).isEmpty {
            heading -= 1
        }
        if heading >= 0, lines[heading].trimmingCharacters(in: .whitespaces).lowercased() == "## setup" {
            lines.removeSubrange(heading ..< start)
        }
        return (lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), setup)
    }

    static func unquote(_ value: String) -> String {
        if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    public static func split(_ line: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var started = false
        for character in line {
            if let open = quote {
                if character == open {
                    quote = nil
                } else {
                    current.append(character)
                }
            } else if character == "\"" || character == "'" {
                quote = character
                started = true
            } else if character == " " || character == "\t" {
                if started {
                    parts.append(current)
                    current = ""
                    started = false
                }
            } else {
                current.append(character)
                started = true
            }
        }
        if started {
            parts.append(current)
        }
        return parts
    }
}

public enum PluginLibrary {
    public static var directory: URL? {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("plugins")
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("plugins"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("plugins"),
            source
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("README.md").path) }
    }

    public static func files(in directory: URL?) -> [(url: URL, manifest: PluginManifest)] {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        var seen = Set<String>()
        return names.filter { $0.hasSuffix(".md") && $0 != "README.md" }.sorted().compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let text = try? String(contentsOf: url, encoding: .utf8), case let .success(manifest) = PluginManifest.parse(text), seen.insert(manifest.id).inserted else {
                return nil
            }
            return (url, manifest)
        }
    }

    public static func load(from directory: URL?) -> [PluginManifest] {
        return files(in: directory).map(\.manifest)
    }

    public static let builtIn: [PluginManifest] = load(from: directory)

    public static var guide: String {
        return directory.flatMap { try? String(contentsOf: $0.appendingPathComponent("README.md"), encoding: .utf8) } ?? "A plugin is a Markdown file: front matter (id, name, summary, kind vm or mcp, command, secrets), the usage guide, then a ```bash setup block."
    }
}
