import Foundation

extension ClientServer {
    func permissionsCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        switch arguments.count {
        case 0:
            guard let body = hooks.callTool("harness", "telegram_permissions", [:]) else {
                return ClientServer.notRunning
            }
            guard let result = body["result"] as? [String: Any], let actions = result["actions"] as? [String: String] else {
                return body["error"] as? String ?? CoreL10n.tr("command.policy.telegram.permissions.are.not.available")
            }
            var lines = [CoreL10n.tr("command.policy.telegram.actions.full.access", CoreL10n.argument(CoreL10n.status(result["enabled"] as? Bool == false ? "off" : "on")), CoreL10n.argument(result["fullAccess"] as? Bool == true ? CoreL10n.tr("command.policy.fullOn") : CoreL10n.status("off")))]
            if result["fullAccess"] as? Bool == true {
                lines.append(CoreL10n.tr("command.policy.a.hook.or.an.automation.still.asks"))
            } else {
                for rule in ["allow", "confirm", "deny"] {
                    let names = actions.filter { $0.value == rule }.keys.sorted()
                    if !names.isEmpty {
                        lines.append("**\(rule)** (\(names.count)): \(names.joined(separator: ", "))")
                    }
                }
            }
            let blocked = result["blockedChats"] as? [String] ?? []
            lines.append(CoreL10n.tr("command.policy.blocked.chats", CoreL10n.argument(blocked.isEmpty ? CoreL10n.status("none") : blocked.joined(separator: ", "))))
            return lines.joined(separator: "\n")
        case 2 where arguments[0].lowercased() == "full" && ["on", "off"].contains(arguments[1].lowercased()):
            return toolReply("harness", "set_full_access", ["enabled": arguments[1].lowercased() == "on"])
        case 2 where ["allow", "confirm", "deny"].contains(arguments[1].lowercased()):
            return toolReply("harness", "set_telegram_permission", ["action": arguments[0], "rule": arguments[1].lowercased()])
        default:
            return CoreL10n.tr("command.policy.usage.permissions.permissions.action.allow.confirm.deny")
        }
    }

    func blockCommand(_ input: CommandInput) -> String {
        let name = input.name
        let arguments = input.arguments
        let id = input.id
        guard let chat = arguments.first else {
            return CoreL10n.tr("command.policy.usage.chat.or.id", CoreL10n.argument(name))
        }
        return toolReply("harness", "block_chat", ["chat": chat, "blocked": name == "block"])
    }

    func scriptsCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        switch arguments.count {
        case 0:
            return toolReply("harness", "mac_script_rules", [:])
        case 2 where ["allow", "confirm", "deny"].contains(arguments[1].lowercased()):
            return toolReply("harness", "set_mac_script_rule", ["script": arguments[0], "rule": arguments[1].lowercased()])
        default:
            return CoreL10n.tr("command.policy.usage.scripts.or.scripts.script.allow.confirm")
        }
    }

    func secretsCommand(_ input: CommandInput) -> String {
        let name = input.name
        let arguments = input.arguments
        if arguments.isEmpty {
            return toolReply("secrets", "list_secrets", [:])
        }
        if arguments[0].lowercased() == "add", arguments.count >= 2 {
            let reason = arguments.dropFirst(2).joined(separator: " ")
            return toolReply("secrets", "request_secret", ["name": arguments[1], "reason": reason.isEmpty ? "Requested from the chat." : reason])
        }
        guard arguments.count == 2, arguments[0].lowercased() == "remove" else {
            return CoreL10n.tr("command.policy.usage.secrets.secrets.add.name.what.it")
        }
        return toolReply("secrets", "remove_secret", ["name": arguments[1]])
    }

    func approvalsCommand(_ input: CommandInput) -> String {
        switch input.arguments.first?.lowercased() {
        case "ask":
            return toolReply("harness", "set_auto_approve", ["enabled": false])
        case "auto":
            return toolReply("harness", "set_auto_approve", ["enabled": true])
        default:
            return CoreL10n.tr("command.policy.usage.approvals.ask.the.agent.asks.before")
        }
    }
}
