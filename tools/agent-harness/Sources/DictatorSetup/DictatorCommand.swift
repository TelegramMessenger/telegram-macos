import Foundation

public enum APIKeySource: Equatable {
    case standardInput
    case environment(String)
}

public struct SetupCall: Equatable {
    public var path: String
    public var strings: [String: String] = [:]
    public var flags: [String: Bool] = [:]
    public var apiKey: APIKeySource?

    public init(_ path: String, strings: [String: String] = [:], flags: [String: Bool] = [:], apiKey: APIKeySource? = nil) {
        self.path = path
        self.strings = strings
        self.flags = flags
        self.apiKey = apiKey
    }

    public func body(key: String?) -> [String: Any] {
        var body: [String: Any] = [:]
        for (name, value) in strings {
            body[name] = value
        }
        for (name, value) in flags {
            body[name] = value
        }
        if let key {
            body["apiKey"] = key
        }
        return body
    }
}

public enum DictatorCommand: Equatable {
    case status(json: Bool)
    case doctor(json: Bool)
    case setup(SetupCall)
    case launch(timeout: Int)
    case guide
    case mcp
    case help
}

public struct DictatorUsageError: Error, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

public enum DictatorCLI {
    public static let executableName = "dictator"
    public static let setupBase = "/v1/setup/"

    public static let usage = """
    usage: dictator <command>

    Set up and check Dictator, the Mac app that runs a personal AI agent for Telegram.
    AI agents: run `dictator guide` first.

      status [--json]                 is Dictator running, and what is it doing
      doctor [--json]                 every setup step: done, in progress, or what is missing and who must do it
      launch [--timeout <seconds>]    open Dictator and wait until it answers
      guide                           a playbook for AI agents that set Dictator up for a user
      mcp                             run as an MCP server on stdin/stdout

      setup provision                 set up the agent's computer, retry a failed setup, or start the agent
      setup provider --provider <id> [--model <id>] [--base-url <local url>] [--api-key-stdin | --api-key-env <NAME>]
                                      connect a model provider with a key the user gave you
                                      (openrouter, anthropic, openai, xai, ollama-cloud, ollama, lmstudio)
      setup chatgpt [--model <id>]    open the ChatGPT sign-in in the browser; the user signs in
      setup connect                   ask Telegram to connect; the user clicks Allow in Telegram
      setup open <target>             open a Dictator page or a System Settings pane for the user
                                      (overview, dictation, plugins, model, computer, telegram, mac, memory,
                                      updates, accessibility, microphone, speech, automation,
                                      screen_recording, login_items)
      setup plugins install <id>      install one of Dictator's built-in plugins
      setup preferences [--launch-at-login on|off] [--menu-bar-only on|off] [--keep-awake on|off]
                        [--auto-update-agent on|off] [--auto-install-updates on|off]

    Exit codes: 0 done, 1 failed, 2 usage, 3 Dictator isn't running, 4 refused by Dictator.

    """

    static let preferenceFlags: [String: String] = [
        "--launch-at-login": "launchAtLogin",
        "--menu-bar-only": "menuBarOnly",
        "--keep-awake": "keepAwake",
        "--auto-update-agent": "autoUpdateAgent",
        "--auto-install-updates": "autoInstallUpdates"
    ]

    public static func parse(_ arguments: [String]) -> Result<DictatorCommand, DictatorUsageError> {
        guard let command = arguments.first else {
            return .success(.help)
        }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "status":
            return flagsOnly(rest, allowed: ["--json"]).map { .status(json: $0.contains("--json")) }
        case "doctor":
            return flagsOnly(rest, allowed: ["--json"]).map { .doctor(json: $0.contains("--json")) }
        case "guide":
            return rest.isEmpty ? .success(.guide) : .failure(DictatorUsageError("guide takes no arguments"))
        case "mcp":
            return rest.isEmpty ? .success(.mcp) : .failure(DictatorUsageError("mcp takes no arguments"))
        case "help", "-h", "--help":
            return .success(.help)
        case "launch":
            if rest.isEmpty {
                return .success(.launch(timeout: 60))
            }
            guard rest.count == 2, rest[0] == "--timeout", let seconds = Int(rest[1]), (1 ... 600).contains(seconds) else {
                return .failure(DictatorUsageError("usage: dictator launch [--timeout <1-600 seconds>]"))
            }
            return .success(.launch(timeout: seconds))
        case "setup":
            return parseSetup(rest).map { .setup($0) }
        default:
            return .failure(DictatorUsageError("unknown command \(command); see dictator help"))
        }
    }

    static func flagsOnly(_ arguments: [String], allowed: Set<String>) -> Result<Set<String>, DictatorUsageError> {
        if let unknown = arguments.first(where: { !allowed.contains($0) }) {
            return .failure(DictatorUsageError("unknown option \(unknown)"))
        }
        return .success(Set(arguments))
    }

    static func options(_ arguments: [String], values: Set<String>, switches: Set<String> = []) -> Result<([String: String], Set<String>), DictatorUsageError> {
        var found: [String: String] = [:]
        var on: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            if switches.contains(name) {
                on.insert(name)
                index += 1
                continue
            }
            guard values.contains(name) else {
                return .failure(DictatorUsageError("unknown option \(name)"))
            }
            guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else {
                return .failure(DictatorUsageError("\(name) needs a value"))
            }
            found[name] = arguments[index + 1]
            index += 2
        }
        return .success((found, on))
    }

    static func parseSetup(_ arguments: [String]) -> Result<SetupCall, DictatorUsageError> {
        guard let action = arguments.first else {
            return .failure(DictatorUsageError("usage: dictator setup provision|provider|chatgpt|connect|open|plugins|preferences"))
        }
        let rest = Array(arguments.dropFirst())
        switch action {
        case "provision", "connect":
            guard rest.isEmpty else {
                return .failure(DictatorUsageError("setup \(action) takes no arguments"))
            }
            return .success(SetupCall(setupBase + action))
        case "provider":
            return options(rest, values: ["--provider", "--model", "--base-url", "--api-key-env"], switches: ["--api-key-stdin"]).flatMap { values, switches in
                guard let provider = values["--provider"] else {
                    return .failure(DictatorUsageError("setup provider needs --provider <id>"))
                }
                if switches.contains("--api-key-stdin"), values["--api-key-env"] != nil {
                    return .failure(DictatorUsageError("use --api-key-stdin or --api-key-env, not both"))
                }
                var call = SetupCall(setupBase + "provider", strings: ["provider": provider])
                call.strings["model"] = values["--model"]
                call.strings["baseURL"] = values["--base-url"]
                if switches.contains("--api-key-stdin") {
                    call.apiKey = .standardInput
                } else if let name = values["--api-key-env"] {
                    call.apiKey = .environment(name)
                }
                return .success(call)
            }
        case "chatgpt":
            return options(rest, values: ["--model"]).map { values, _ in
                var call = SetupCall(setupBase + "chatgpt/start")
                call.strings["model"] = values["--model"]
                return call
            }
        case "open":
            guard rest.count == 1 else {
                return .failure(DictatorUsageError("usage: dictator setup open <target>"))
            }
            return .success(SetupCall(setupBase + "open", strings: ["target": rest[0]]))
        case "plugins":
            let id = rest.first == "install" ? Array(rest.dropFirst()) : rest
            guard id.count == 1 else {
                return .failure(DictatorUsageError("usage: dictator setup plugins install <id>"))
            }
            return .success(SetupCall(setupBase + "plugins/install", strings: ["id": id[0]]))
        case "preferences":
            return options(rest, values: Set(preferenceFlags.keys)).flatMap { values, _ in
                guard !values.isEmpty else {
                    return .failure(DictatorUsageError("give at least one of \(preferenceFlags.keys.sorted().joined(separator: ", "))"))
                }
                var flags: [String: Bool] = [:]
                for (flag, value) in values {
                    guard let on = onOff(value) else {
                        return .failure(DictatorUsageError("\(flag) takes on or off"))
                    }
                    flags[preferenceFlags[flag]!] = on
                }
                return .success(SetupCall(setupBase + "preferences", flags: flags))
            }
        default:
            return .failure(DictatorUsageError("unknown setup step \(action); see dictator help"))
        }
    }

    static func onOff(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "on", "true", "yes", "1":
            return true
        case "off", "false", "no", "0":
            return false
        default:
            return nil
        }
    }

    public static func exitCode(status: Int) -> Int32 {
        switch status {
        case 200 ..< 300:
            return 0
        case 403:
            return 4
        default:
            return 1
        }
    }

    public static func refusalHint(_ response: DictatorResponse) -> String {
        let error = response.error ?? "HTTP \(response.status)"
        guard response.status == 403 else {
            return error
        }
        return error + " (Dictator only answers its own signed tools; use the dictator inside Dictator.app)"
    }

    public static func doctorText(_ report: [String: Any]) -> String {
        let ready = report["ready"] as? Bool == true
        var lines = ["Dictator \(report["appVersion"] as? String ?? ""): \(ready ? "ready" : "not ready yet")"]
        for step in report["steps"] as? [[String: Any]] ?? [] {
            let state = step["state"] as? String ?? "?"
            lines.append("[\(state)] \(step["title"] as? String ?? step["id"] as? String ?? ""): \(step["detail"] as? String ?? "")")
            guard state != "done" else { continue }
            if let human = step["humanAction"] as? String {
                lines.append("    the user: \(human)")
            }
            if let next = step["nextAction"] as? [String: Any], let kind = next["kind"] as? String, let value = next["value"] as? String {
                switch kind {
                case "open_url":
                    lines.append("    open: \(value)")
                case "open_settings":
                    lines.append("    next: dictator setup open \(value)")
                case "wait":
                    lines.append("    wait about \(value) s, then check again")
                default:
                    lines.append("    next: \(value)")
                }
            }
        }
        if let next = report["next"] as? String {
            lines.append("Next step: \(next)")
        }
        return lines.joined(separator: "\n")
    }

    public static func statusText(_ status: [String: Any]) -> String {
        var parts = ["phase \(status["phase"] as? String ?? "unknown")"]
        if let detail = status["detail"] as? String, !detail.isEmpty {
            parts.append(detail)
        }
        parts.append(status["paired"] as? Bool == true ? "connected to Telegram" : "not connected to Telegram")
        parts.append(status["hasKey"] as? Bool == true ? "model: \(status["providerTitle"] as? String ?? "") \(status["model"] as? String ?? "")" : "no model yet")
        if status["lockdown"] as? Bool == true {
            parts.append("Lockdown on")
        }
        parts.append(status["ready"] as? Bool == true ? "agent ready" : "agent not ready")
        return "Dictator: " + parts.joined(separator: "; ")
    }

    public static func appBundle(executable: URL?) -> URL? {
        guard let executable else { return nil }
        let macOS = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard ["MacOS", "Helpers"].contains(macOS.lastPathComponent), contents.lastPathComponent == "Contents", app.pathExtension == "app" else {
            return nil
        }
        return app
    }

    public static func mcpExecutablePath(executable: URL?) -> String {
        return executable?.resolvingSymlinksInPath().path ?? "/Applications/Dictator.app/Contents/Helpers/dictator"
    }
}
