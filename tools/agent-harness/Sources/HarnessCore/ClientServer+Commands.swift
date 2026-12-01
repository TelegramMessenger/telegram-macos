import Foundation

extension ClientServer {
    static let commands: [ChatCommand] = [
        ChatCommand(names: ["harness", "commands"], help: nil, run: { $0.harnessCommand($1) }),
        ChatCommand(names: ["status"], help: CoreL10n.tr("command.help.status"), run: { $0.statusCommand($1) }),
        ChatCommand(names: ["model"], help: CoreL10n.tr("command.help.model"), run: { $0.modelCommand($1) }),
        ChatCommand(names: ["models"], help: CoreL10n.tr("command.help.models"), run: { $0.modelsCommand($1) }),
        ChatCommand(names: ["plugins"], help: CoreL10n.tr("command.help.plugins"), run: { $0.pluginsCommand($1) }),
        ChatCommand(names: ["install"], help: CoreL10n.tr("command.help.install"), run: { $0.installCommand($1) }),
        ChatCommand(names: ["tasks"], help: CoreL10n.tr("command.help.tasks"), run: { $0.tasksCommand($1) }),
        ChatCommand(names: ["stop"], help: nil, run: { $0.stopCommand($1) }),
        ChatCommand(names: ["automations"], help: CoreL10n.tr("command.help.automations"), run: { $0.automationsCommand($1) }),
        ChatCommand(names: ["pause", "resume", "cancel"], help: nil, run: { $0.pauseCommand($1) }),
        ChatCommand(names: ["agents"], help: CoreL10n.tr("command.help.agents"), run: { $0.agentsCommand($1) }),
        ChatCommand(names: ["memory"], help: CoreL10n.tr("command.help.memory"), run: { $0.memoryCommand($1) }),
        ChatCommand(names: ["remember"], help: nil, run: { $0.rememberCommand($1) }),
        ChatCommand(names: ["forget"], help: nil, run: { $0.forgetCommand($1) }),
        ChatCommand(names: ["recall"], help: CoreL10n.tr("command.help.recall"), run: { $0.recallCommand($1) }),
        ChatCommand(names: ["mcp"], help: CoreL10n.tr("command.help.mcp"), run: { $0.mcpCommand($1) }),
        ChatCommand(names: ["plugin"], help: CoreL10n.tr("command.help.plugin"), run: { $0.pluginCommand($1) }),
        ChatCommand(names: ["uninstall"], help: nil, run: { $0.uninstallCommand($1) }),
        ChatCommand(names: ["vm"], help: CoreL10n.tr("command.help.vm"), run: { $0.vmCommand($1) }),
        ChatCommand(names: ["permissions"], help: CoreL10n.tr("command.help.permissions"), run: { $0.permissionsCommand($1) }),
        ChatCommand(names: ["block", "unblock"], help: nil, run: { $0.blockCommand($1) }),
        ChatCommand(names: ["scripts"], help: CoreL10n.tr("command.help.scripts"), run: { $0.scriptsCommand($1) }),
        ChatCommand(names: ["secrets"], help: CoreL10n.tr("command.help.secrets"), run: { $0.secretsCommand($1) }),
        ChatCommand(names: ["approvals"], help: CoreL10n.tr("command.help.approvals"), run: { $0.approvalsCommand($1) }),
        ChatCommand(names: ["login", "logout"], help: CoreL10n.tr("command.help.login"), run: { $0.loginCommand($1) }),
        ChatCommand(names: ["restart"], help: CoreL10n.tr("command.help.restart"), run: { $0.restartCommand($1) }),
        ChatCommand(names: ["limit"], help: CoreL10n.tr("command.help.limit"), run: { $0.limitCommand($1) }),
        ChatCommand(names: ["ask"], help: CoreL10n.tr("command.help.ask"), run: { $0.askCommand($1) }),
        ChatCommand(names: ["hooks"], help: CoreL10n.tr("command.help.hooks"), run: { $0.hooksCommand($1) }),
        ChatCommand(names: ["log"], help: CoreL10n.tr("command.help.log"), run: { $0.logCommand($1) }),
        ChatCommand(names: ["tools"], help: CoreL10n.tr("command.help.tools"), run: { $0.toolsCommand($1) }),
        ChatCommand(names: ["tool"], help: nil, run: { $0.toolCommand($1) }),
        ChatCommand(names: ["loop"], help: CoreL10n.tr("command.help.loop"), run: { $0.loopCommand($1) })
    ]

    static var commandHelp: String {
        return ([CoreL10n.tr("command.help.heading")] + commands.compactMap(\.help)).joined(separator: "\n")
    }

    static var commandList: [(command: String, description: String)] {
        let known = Set(commands.flatMap(\.names))
        return commands.flatMap { command -> [(command: String, description: String)] in
            guard let help = command.help, let colon = help.range(of: ": ") else {
                return []
            }
            let summary = help[colon.upperBound...].components(separatedBy: "; ").first ?? ""
            let description = summary.prefix(1).uppercased() + summary.dropFirst()
            let names = help[..<colon.lowerBound].components(separatedBy: ",").compactMap { part -> String? in
                let word = part.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
                return word.hasPrefix("/") ? String(word.dropFirst()) : nil
            }
            return names.filter { known.contains($0) }.map { ($0, description) }
        }
    }

    static var suggestedCommands: [(command: String, description: String)] {
        return commandList + [PlanMode.command, GoalCommand.suggestion]
    }

    func availableCommands() -> [[String: String]] {
        let builtIn = ClientServer.suggestedCommands
        let taken = Set(ClientServer.commands.flatMap(\.names) + [PlanMode.command.command, GoalCommand.suggestion.command])
        let plugins = (integrations?.commands ?? []).filter { !taken.contains($0.command.name) }.map { (command: $0.command.name, description: "From the \($0.plugin.name) plugin") }
        return (builtIn + plugins).map { ["command": $0.command, "description": $0.description] }
    }

    func handleCommand(_ request: HTTPRequest, writer: SocketWriter) {
        guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let text = object["text"] as? String else {
            writer.respondJSON(status: 400, ["error": "expected {\"text\": \"/command ...\"}"])
            return
        }
        guard let reply = command(text, chat: ClientServer.chatId(object["chat"]), agent: object["agent"].flatMap { $0 is NSNull ? nil : $0 }) else {
            writer.respondJSON(status: 200, ["handled": false])
            return
        }
        journal.log("client", "command \(text.split(separator: " ").first ?? "")")
        writer.respondJSON(status: 200, ["handled": true, "reply": reply])
    }

    func command(_ text: String, chat: String? = nil, agent: Any? = nil) -> String? {
        guard var input = CommandInput(text), let command = ClientServer.commands.first(where: { $0.names.contains(input.name) }) else {
            return nil
        }
        input.chat = chat
        input.agent = agent
        return command.run(self, input)
    }

    static var notRunning: String { CoreL10n.tr("command.notRunning") }

    func toolReply(_ service: String, _ tool: String, _ arguments: [String: Any]) -> String {
        guard let body = hooks.callTool(service, tool, arguments) else {
            return ClientServer.notRunning
        }
        guard body["ok"] as? Bool != false else {
            return "\(tool) failed: \(body["error"] as? String ?? "unknown error")"
        }
        let result = body["result"] ?? NSNull()
        if let text = result as? String {
            return text
        }
        guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]) else {
            return "Done."
        }
        let json = String(decoding: data, as: UTF8.self)
        return "```\n\(json.count > 3500 ? String(json.prefix(3500)) + "\n…" : json)\n```"
    }
}
