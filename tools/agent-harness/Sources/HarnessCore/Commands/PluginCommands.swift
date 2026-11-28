import Foundation

extension ClientServer {
    func pluginsCommand(_ input: CommandInput) -> String {
        guard let integrations else {
            return CoreL10n.tr("command.plugin.plugins.are.not.available")
        }
        return integrations.all.map { "\(integrations.installedAt($0.id) == nil ? "○" : "●") \($0.id): \($0.localizedSummary)" }.joined(separator: "\n") + CoreL10n.tr("command.plugin.installHint")
    }

    func installCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        guard let plugin = arguments.first else {
            return CoreL10n.tr("command.plugin.usage.install.plugin.see.plugins")
        }
        switch hooks.installPlugin(plugin) {
        case .success:
            return CoreL10n.tr("command.plugin.installed", CoreL10n.argument(plugin))
        case let .failure(error):
            return CoreL10n.tr("command.plugin.couldn.t.install", CoreL10n.argument(plugin), CoreL10n.argument(error.localizedMessage))
        }
    }

    func mcpCommand(_ input: CommandInput) -> String {
        let name = input.name
        let arguments = input.arguments
        let rest = input.rest
        let id = input.id
        let verb = arguments.first?.lowercased()
        let target = arguments.count > 1 ? arguments[1].lowercased() : ""
        switch verb {
        case nil:
            guard let body = hooks.callTool("macmcp", "list_mac_tools", [:]) else {
                return ClientServer.notRunning
            }
            let servers = (body["result"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []
            guard body["ok"] as? Bool != false, !servers.isEmpty else {
                return body["error"] as? String ?? CoreL10n.tr("command.plugin.no.mcp.servers.yet.add.one.with")
            }
            return servers.map { server in
                let state = server["enabled"] as? Bool == false ? "off" : (server["error"] as? String).map { "error: \($0)" } ?? CoreL10n.tr("command.plugin.tools", (server["tools"] as? [Any])?.count ?? 0)
                return "\(server["enabled"] as? Bool == false ? "○" : "●") \(server["id"] as? String ?? "") (\(server["name"] as? String ?? "")): \(state)"
            }.joined(separator: "\n")
        case "add" where !target.isEmpty:
            var object: [String: Any] = ["id": target]
            if arguments.count > 2 {
                object["name"] = arguments[1]
                object["command"] = rest.dropFirst(arguments[0].count).trimmingCharacters(in: .whitespaces).dropFirst(arguments[1].count).trimmingCharacters(in: .whitespaces)
            }
            return toolReply("harness", "add_mac_server", object)
        case "remove" where !target.isEmpty:
            return toolReply("harness", "remove_mac_server", ["id": target])
        case "on" where !target.isEmpty, "off" where !target.isEmpty:
            return toolReply("harness", "set_mac_server_enabled", ["id": target, "enabled": verb == "on"])
        case "tools" where !target.isEmpty:
            guard let body = hooks.callTool("macmcp", "list_mac_tools", [:]) else {
                return ClientServer.notRunning
            }
            let servers = (body["result"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []
            guard let server = servers.first(where: { ($0["id"] as? String)?.lowercased() == target }) else {
                return body["error"] as? String ?? CoreL10n.tr("command.plugin.no.mcp.server.see.mcp", CoreL10n.argument(target))
            }
            if let error = server["error"] as? String {
                return "\(target): \(error)"
            }
            let tools = server["tools"] as? [[String: Any]] ?? []
            guard !tools.isEmpty else {
                return CoreL10n.tr("command.plugin.has.no.tools.yet.turn.it.on", CoreL10n.argument(target), CoreL10n.argument(target))
            }
            return tools.map { "\($0["name"] as? String ?? ""): \($0["rule"] as? String ?? "confirm")" }.joined(separator: "\n") + "\n\nChange one with /mcp rule \(target) <tool> allow|confirm|deny."
        case "rule" where arguments.count == 4:
            return toolReply("harness", "set_mac_tool_rule", ["server": target, "tool": arguments[2], "rule": arguments[3].lowercased()])
        default:
            return CoreL10n.tr("command.plugin.usage.mcp.mcp.add.preset.or.id")
        }
    }

    func pluginCommand(_ input: CommandInput) -> String {
        let name = input.name
        let rest = input.rest
        let id = input.id
        guard rest.contains("---") else {
            return CoreL10n.tr("command.plugin.send.plugin.followed.by.a.plugin.md")
        }
        guard let body = hooks.callTool("plugins", "create_plugin", ["markdown": rest]) else {
            return ClientServer.notRunning
        }
        guard body["ok"] as? Bool != false, let id = ((body["result"] as? [String: Any])?["plugin"] as? [String: Any])?["id"] as? String else {
            return CoreL10n.tr("command.plugin.couldn.t.save.the.plugin", CoreL10n.argument(body["error"] as? String ?? "failed"))
        }
        switch hooks.installPlugin(id) {
        case .success:
            return CoreL10n.tr("command.plugin.saved.and.installed", CoreL10n.argument(id))
        case let .failure(error):
            return CoreL10n.tr("command.plugin.saved.but.installing.failed.try.install", CoreL10n.argument(id), CoreL10n.argument(error.localizedMessage), CoreL10n.argument(id))
        }
    }

    func uninstallCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        let id = input.id
        guard let plugin = arguments.first else {
            return CoreL10n.tr("command.plugin.usage.uninstall.plugin.see.plugins")
        }
        return toolReply("plugins", "remove_plugin", ["id": plugin])
    }
}
