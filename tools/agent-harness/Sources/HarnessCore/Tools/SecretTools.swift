import Foundation

extension ToolCatalog {
    public static let secrets = ToolService(id: "secrets", instructions: "Secrets the user stores in Dictator for you, delivered as environment variables in ~/.harness/secrets.env.", unavailable: "secrets are not available in this mode", tools: [
        tool("request_secret", "Ask the user for a secret (API key, token, password) by environment variable name. The user types the value in Dictator on the Mac; you never see it. Once set, it is in ~/.harness/secrets.env: run `source ~/.harness/secrets.env` and use $NAME. Never print, echo or log the value. Never ask the user to paste secrets in the chat.",
             ["name": ["type": "string", "description": "Environment variable name, A-Z 0-9 _, e.g. OPENWEATHER_API_KEY."], "reason": ["type": "string", "description": "One sentence shown to the user: what it is for and where to get it."]], required: ["name", "reason"]),
        tool("list_secrets", "Names of the secrets the user has stored for you (values are never shown). They are exported by ~/.harness/secrets.env.", [:]),
        tool("remove_secret", "Delete a stored secret when the user asks to forget or revoke it. It disappears from Dictator and from ~/.harness/secrets.env right away.",
             ["name": ["type": "string", "description": "Environment variable name from list_secrets."]], required: ["name"])
    ])
}

final class SecretToolHandler: ToolHandler {
    static let wait: TimeInterval = 170

    private let secrets: SecretVault
    private let journal: Journal

    init(secrets: SecretVault, journal: Journal) {
        self.secrets = secrets
        self.journal = journal
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        switch tool {
        case "list_secrets":
            return .ok(["names": secrets.names, "file": "~/.harness/secrets.env"], ["env": secrets.envFile()])
        case "remove_secret":
            let name = arguments.trimmed("name").uppercased()
            guard secrets.names.contains(name) else {
                return .fail("no stored secret \(name); see list_secrets")
            }
            do {
                try secrets.remove(name)
            } catch {
                return .fail("couldn't remove \(name): \(error)")
            }
            journal.log("secrets", "agent removed \(name)")
            return .ok(["name": name, "removed": true], ["env": secrets.envFile()])
        case "request_secret":
            let name = arguments.trimmed("name").uppercased()
            guard SecretVault.isValidName(name) else {
                return .fail("name must look like an environment variable, e.g. GITHUB_TOKEN")
            }
            let reason = arguments.trimmed("reason")
            journal.log("secrets", "agent asked for \(name)")
            if secrets.request(name, reason: reason, wait: ProxyServer.secretWait) {
                journal.log("secrets", "\(name) delivered to the VM")
                let usage = SecretVault.macOnly.contains(name) ? "It stays in Dictator on the Mac and never reaches the VM; tgapp deploy uses it through Dictator." : "source ~/.harness/secrets.env, then use $\(name). Never print it."
                return .ok(["name": name, "available": true, "usage": usage], ["env": secrets.envFile()])
            }
            return .ok(["name": name, "available": false, "message": "The user hasn't added \(name) yet. It is waiting in Dictator → Secrets. Tell the user, and call request_secret again after they confirm."])
        default:
            return .fail("unknown secrets action")
        }
    }
}
