import Foundation

public struct MacMCPImport: Equatable {
    public enum Source: String, Equatable {
        case command
        case url
        case json
        case slashCommand
        case cli
    }

    public var source: Source
    public var name: String?
    public var presetId: String?
    public var command: String = ""
    public var args: [String] = []
    public var url: String?
    public var env: [String: String] = [:]

    public var isRemote: Bool {
        return url?.isEmpty == false
    }

    public var commandLine: String {
        if let url, !url.isEmpty {
            return url
        }
        return ([command] + args).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    }

    public var suggestedName: String {
        if let name, !name.isEmpty {
            return name
        }
        if let presetId {
            return presetId
        }
        if let url, let host = URL(string: url)?.host {
            let parts = host.split(separator: ".").filter { !["www", "mcp", "api", "com", "app", "io", "dev", "ai", "net", "org"].contains($0) }
            return parts.first.map(String.init) ?? host
        }
        return MacMCPImport.name(fromCommand: command, args: args)
    }

    public func server(id: String, name: String, secrets: [String] = []) -> MacMCPServer {
        if let url, !url.isEmpty {
            return MacMCPServer(id: id, name: name, command: "", args: [], url: url, env: env, secrets: secrets)
        }
        return MacMCPServer(id: id, name: name, command: command, args: args, env: env, secrets: secrets)
    }

    public static func parse(_ text: String) -> Result<MacMCPImport, HarnessFailure> {
        var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("$ ") {
            line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        guard !line.isEmpty else {
            return .failure(HarnessFailure("paste a command, an https address or an MCP config"))
        }
        if line.hasPrefix("{") || line.hasPrefix("\"") {
            return json(line)
        }
        line = line.replacingOccurrences(of: "\\\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        let lower = line.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return .success(MacMCPImport(source: .url, url: line))
        }
        let tokens = PluginManifest.split(line)
        guard let first = tokens.first else {
            return .failure(HarnessFailure("paste a command, an https address or an MCP config"))
        }
        if first == "/mcp" {
            return slashCommand(Array(tokens.dropFirst()))
        }
        if tokens.count > 2, ["claude", "codex", "gemini", "cursor-agent", "amp", "qwen"].contains(first), tokens[1] == "mcp" {
            return cli(Array(tokens.dropFirst(2)))
        }
        return command(tokens, source: .command)
    }

    private static func command(_ tokens: [String], source: Source) -> Result<MacMCPImport, HarnessFailure> {
        var result = MacMCPImport(source: source)
        var rest = tokens[...]
        if rest.first == "env" {
            rest = rest.dropFirst()
        }
        while let token = rest.first, let assignment = environmentAssignment(token) {
            result.env[assignment.key] = assignment.value
            rest = rest.dropFirst()
        }
        guard let program = rest.first else {
            return .failure(HarnessFailure("there's no command to run"))
        }
        guard !program.hasPrefix("/mcp"), !program.hasPrefix("-") else {
            return .failure(HarnessFailure("\(program) isn't a command; paste the command that starts the server, like npx -y some-mcp-server"))
        }
        if program.lowercased().hasPrefix("http://") || program.lowercased().hasPrefix("https://") {
            result.url = program
            return .success(result)
        }
        result.command = program
        result.args = Array(rest.dropFirst())
        return .success(result)
    }

    private static func slashCommand(_ tokens: [String]) -> Result<MacMCPImport, HarnessFailure> {
        guard tokens.first?.lowercased() == "add", tokens.count > 1 else {
            return .failure(HarnessFailure("only /mcp add can be pasted here"))
        }
        let id = tokens[1].lowercased()
        guard tokens.count > 3 else {
            return .success(MacMCPImport(source: .slashCommand, name: tokens.count > 2 ? tokens[2] : nil, presetId: id))
        }
        return command(Array(tokens.dropFirst(3)), source: .slashCommand).map { parsed in
            var parsed = parsed
            parsed.name = tokens[2]
            return parsed
        }
    }

    private static func cli(_ tokens: [String]) -> Result<MacMCPImport, HarnessFailure> {
        guard let verb = tokens.first else {
            return .failure(HarnessFailure("only mcp add can be pasted here"))
        }
        if verb == "add-json", tokens.count > 2 {
            return json(tokens[2]).map { parsed in
                var parsed = parsed
                parsed.source = .cli
                parsed.name = tokens[1]
                return parsed
            }
        }
        guard verb == "add" else {
            return .failure(HarnessFailure("only mcp add can be pasted here"))
        }
        let valued: Set<String> = ["-t", "--transport", "-s", "--scope", "-e", "--env", "-H", "--header", "--url", "--bearer-token-env-var", "--timeout", "--description", "--include-tools", "--exclude-tools"]
        var env: [String: String] = [:]
        var url: String?
        var positional: [String] = []
        var index = 1
        while index < tokens.count {
            let token = tokens[index]
            if token == "--" {
                positional.append(contentsOf: tokens[(index + 1)...])
                break
            }
            if !positional.isEmpty, positional.count > 1 || !token.hasPrefix("-") {
                positional.append(token)
                index += 1
                continue
            }
            if token.hasPrefix("-") {
                let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
                let flag = parts[0]
                var value: String?
                if parts.count == 2 {
                    value = parts[1]
                } else if valued.contains(flag), index + 1 < tokens.count {
                    value = tokens[index + 1]
                    index += 1
                }
                if let value {
                    switch flag {
                    case "-e", "--env":
                        if let assignment = environmentAssignment(value) {
                            env[assignment.key] = assignment.value
                        }
                    case "--url":
                        url = value
                    default:
                        break
                    }
                }
                index += 1
                continue
            }
            positional.append(token)
            index += 1
        }
        guard let name = positional.first else {
            return .failure(HarnessFailure("the command has no server name"))
        }
        if let url {
            return .success(MacMCPImport(source: .cli, name: name, url: url, env: env))
        }
        guard positional.count > 1 else {
            return .failure(HarnessFailure("the command has no server command or address"))
        }
        return command(Array(positional.dropFirst()), source: .cli).map { parsed in
            var parsed = parsed
            parsed.name = name
            parsed.env.merge(env) { current, _ in current }
            return parsed
        }
    }

    private static func json(_ text: String) -> Result<MacMCPImport, HarnessFailure> {
        let candidates = [text, "{\(text)}", "{\(text.trimmingCharacters(in: CharacterSet(charactersIn: ", \n")))}"]
        guard let object = candidates.lazy.compactMap({ candidate in
            candidate.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }).first else {
            return .failure(HarnessFailure("this isn't valid JSON"))
        }
        guard let found = serverEntry(object) else {
            return .failure(HarnessFailure("the JSON has no server with a command or url"))
        }
        let entry = found.1
        var result = MacMCPImport(source: .json, name: found.0)
        result.env = (entry["env"] as? [String: Any] ?? [:]).compactMapValues { value in
            (value as? String) ?? (value as? NSNumber)?.stringValue
        }
        if let url = ["url", "serverUrl", "httpUrl", "uri"].lazy.compactMap({ entry[$0] as? String }).first(where: { !$0.isEmpty }) {
            result.url = url
            return .success(result)
        }
        guard let command = entry["command"] as? String, !command.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure(HarnessFailure("the server has no command or url"))
        }
        let args = (entry["args"] as? [Any] ?? []).compactMap { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue }
        if args.isEmpty, command.contains(" ") {
            let parts = PluginManifest.split(command)
            result.command = parts[0]
            result.args = Array(parts.dropFirst())
        } else {
            result.command = command
            result.args = args
        }
        return .success(result)
    }

    private static func serverEntry(_ object: [String: Any]) -> (String?, [String: Any])? {
        if isServer(object) {
            return (object["name"] as? String, object)
        }
        for key in ["mcpServers", "servers", "mcp_servers", "context_servers", "mcp"] {
            if let servers = object[key] as? [String: Any], let found = serverEntry(servers) {
                return found
            }
        }
        for key in object.keys.sorted() {
            if let entry = object[key] as? [String: Any], isServer(entry) {
                return (key, entry)
            }
        }
        return nil
    }

    private static func isServer(_ object: [String: Any]) -> Bool {
        return ["command", "url", "serverUrl", "httpUrl", "uri"].contains { object[$0] is String }
    }

    private static func environmentAssignment(_ token: String) -> (key: String, value: String)? {
        guard let equals = token.firstIndex(of: "=") else {
            return nil
        }
        let key = String(token[..<equals])
        guard let first = key.first, first.isLetter || first == "_", key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            return nil
        }
        return (key, String(token[token.index(after: equals)...]))
    }

    static func name(fromCommand command: String, args: [String]) -> String {
        let program = (command as NSString).lastPathComponent
        if program == "xcrun", args.first == "mcpbridge" {
            return "Xcode"
        }
        let runners: Set<String> = ["npx", "uvx", "bunx", "pnpx", "pipx", "uv", "pnpm", "yarn", "bun", "node", "python", "python3", "deno", "docker", "xcrun", "env"]
        var candidate = program
        if runners.contains(program) {
            let skipped: Set<String> = ["-y", "--yes", "run", "dlx", "exec", "-m", "--rm", "-i", "-it", "--from", "x", "tool"]
            if let package = args.first(where: { !$0.hasPrefix("-") && !skipped.contains($0) }) {
                candidate = package
            }
        }
        candidate = (candidate as NSString).lastPathComponent
        if candidate.hasPrefix("@"), let slash = candidate.firstIndex(of: "/") {
            candidate = String(candidate[candidate.index(after: slash)...])
        }
        if let at = candidate.lastIndex(of: "@"), at != candidate.startIndex {
            candidate = String(candidate[..<at])
        }
        for affix in ["mcp-server-", "server-", "mcp-"] where candidate.hasPrefix(affix) && candidate.count > affix.count {
            candidate = String(candidate.dropFirst(affix.count))
        }
        for affix in ["-mcp-server", "-mcp", "-server", ".py", ".js"] where candidate.hasSuffix(affix) && candidate.count > affix.count {
            candidate = String(candidate.dropLast(affix.count))
        }
        return candidate.isEmpty ? "server" : candidate
    }
}
