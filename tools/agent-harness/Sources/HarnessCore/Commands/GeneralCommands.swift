import Foundation

extension ClientServer {
    func harnessCommand(_ input: CommandInput) -> String {
        let plugins = integrations?.commands ?? []
        guard !plugins.isEmpty else {
            return ClientServer.commandHelp
        }
        return ClientServer.commandHelp + CoreL10n.tr("command.general.plugin.commands.run.by.the.ai.model") + plugins.map { CoreL10n.tr("command.general.pluginSource", CoreL10n.argument($0.command.name), CoreL10n.argument($0.plugin.name)) }.joined(separator: "\n")
    }

    func pluginPrompt(_ text: String) -> String? {
        guard let input = CommandInput(text), let found = integrations?.commands.first(where: { $0.command.name == input.name }) else {
            return nil
        }
        return "[The user ran /\(input.name) from the \(found.plugin.name) plugin (\(found.plugin.id)); its guide is in ~/.harness/plugins/\(found.plugin.id)]\n" + found.command.expand(input.rest)
    }

    func statusCommand(_ input: CommandInput) -> String {
        let status = hooks.status()
        let ready = status["ready"] as? Bool == true
        let detail = [status["detail"], status["phase"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? CoreL10n.status("starting")
        var lines = [ready ? CoreL10n.tr("command.general.agent.is.ready") : CoreL10n.tr("command.general.agent.is.not.ready", CoreL10n.argument(detail))]
        if let model = status["model"] as? String, !model.isEmpty {
            lines.append(CoreL10n.tr("command.general.model", CoreL10n.argument(model)) + ((status["providerTitle"] as? String).map { CoreL10n.tr("command.general.provider", CoreL10n.argument($0)) } ?? ""))
        }
        if status["hasKey"] as? Bool == false {
            lines.append(CoreL10n.tr("command.general.no.model.key.yet.add.one.in"))
        }
        if let internet = status["internet"] as? Bool {
            lines.append(CoreL10n.tr("command.general.internet.in.the.vm", CoreL10n.argument(CoreL10n.status(internet ? "on" : "off"))))
        }
        return lines.joined(separator: "\n")
    }

    func modelCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        if arguments.isEmpty {
            let info = hooks.modelInfo()
            let effort = (info["effort"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return CoreL10n.tr("command.general.model", CoreL10n.argument(info["model"] as? String ?? CoreL10n.status("unknown"))) + (effort.map { CoreL10n.tr("command.general.effort", CoreL10n.argument($0)) } ?? "")
        }
        switch hooks.setModel(arguments[0], arguments.count > 1 ? arguments[1] : nil, nil) {
        case let .success(value):
            return CoreL10n.tr("command.general.switched.to", CoreL10n.argument(value.model)) + (value.effort.isEmpty ? "." : CoreL10n.tr("command.general.effortEnd", CoreL10n.argument(value.effort)))
        case let .failure(error):
            return CoreL10n.tr("command.general.couldn.t.switch.the.model", CoreL10n.argument(error.localizedMessage))
        }
    }

    func modelsCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        switch hooks.models() {
        case let .success(all):
            let models = arguments.isEmpty ? all : all.filter { model in arguments.allSatisfy { model.localizedCaseInsensitiveContains($0) } }
            let shown = models.prefix(40)
            return models.isEmpty ? CoreL10n.tr("command.general.no.models.match") : shown.joined(separator: "\n") + (models.count > shown.count ? CoreL10n.tr("command.general.moreModels", models.count - shown.count) : "")
        case let .failure(error):
            return CoreL10n.tr("command.general.couldn.t.list.models", CoreL10n.argument(error.localizedMessage))
        }
    }

    func limitCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        guard arguments.count == 1, let limit = ["unlimited", "off", "none"].contains(arguments[0].lowercased()) ? UsageCounter.unlimited : Int(arguments[0]) else {
            return CoreL10n.tr("command.general.usage.limit.requests.per.day.or.limit")
        }
        return toolReply("harness", "set_daily_limit", ["limit": limit])
    }

    func logCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        let lines = arguments.first.flatMap { Int($0) }
        var object: [String: Any] = ["lines": min(max(lines ?? 20, 1), 200)]
        let filter = (lines == nil ? arguments : Array(arguments.dropFirst())).joined(separator: " ")
        if !filter.isEmpty {
            object["filter"] = filter
        }
        return toolReply("harness", "recent_log", object)
    }

    func vmCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        if arguments.isEmpty {
            let vm = hooks.vm()
            guard !vm.isEmpty else {
                return CoreL10n.tr("command.general.vm.settings.are.not.available")
            }
            return CoreL10n.tr("command.general.up.to.gb.memory.up.to.gb", CoreL10n.argument(vm["cpus"] ?? "?"), CoreL10n.argument(vm["cpus"] as? Int == 1 ? "CPU" : "CPUs"), CoreL10n.argument(vm["max_cpus"] ?? "?"), CoreL10n.argument(vm["memory_gb"] ?? "?"), CoreL10n.argument(vm["max_memory_gb"] ?? "?"), CoreL10n.argument(vm["disk_gb"] ?? "?"), CoreL10n.argument(CoreL10n.status(vm["internet"] as? Bool == false ? "off" : "on")))
        }
        var cpus: Int?
        var memory: Int?
        var internet: Bool?
        var index = 0
        while index + 1 < arguments.count {
            let value = arguments[index + 1].lowercased()
            switch arguments[index].lowercased() {
            case "cpus", "cpu":
                cpus = Int(value)
            case "memory", "ram":
                memory = Int(value.replacingOccurrences(of: "gb", with: ""))
            case "internet" where value == "on" || value == "off":
                internet = value == "on"
            default:
                return CoreL10n.tr("command.general.usage.vm.cpus.n.memory.gb.internet")
            }
            index += 2
        }
        guard index == arguments.count, cpus != nil || memory != nil || internet != nil else {
            return CoreL10n.tr("command.general.usage.vm.cpus.n.memory.gb.internet")
        }
        switch hooks.changeVM(cpus, memory, internet) {
        case let .success(text):
            return text
        case let .failure(error):
            return CoreL10n.tr("command.general.couldn.t.change.the.vm", CoreL10n.argument(error.localizedMessage))
        }
    }

    func toolsCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments.map { $0.lowercased() }
        if arguments.first == "learned" {
            guard let toolLearning else {
                return CoreL10n.tr("command.general.tool.learning.is.not.available")
            }
            guard arguments.count > 1 else {
                return toolLearning.report()
            }
            switch arguments[1] {
            case "on", "off":
                toolLearning.isEnabled = arguments[1] == "on"
                journal.log("tools", "tool lessons and shortcuts turned \(arguments[1]) by command")
                return arguments[1] == "on" ? CoreL10n.tr("command.general.requests.get.tool.lessons.and.shortcuts.again") : CoreL10n.tr("command.general.requests.no.longer.get.tool.lessons.and")
            case "reset":
                break
            default:
                return CoreL10n.tr("command.general.usage.tools.learned.tools.learned.on.off")
            }
            toolLearning.reset()
            journal.log("tools", "tool lessons erased by command")
            return CoreL10n.tr("command.general.erased.what.the.agent.learned.about.its")
        }
        return ToolCatalog.services.map { "**\($0.id)**: \($0.names.joined(separator: ", "))" }.joined(separator: "\n") + CoreL10n.tr("command.general.toolHint")
    }

    func toolCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        let rest = input.rest
        let id = input.id
        let parts = (arguments.first ?? "").split(separator: "/").map(String.init)
        guard parts.count == 2, let service = ToolCatalog.service(parts[0]), service.names.contains(parts[1]) else {
            return CoreL10n.tr("command.general.usage.tool.service.tool.json.see.tools")
        }
        let json = rest.dropFirst(arguments[0].count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let object = json.isEmpty ? [:] : (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            return CoreL10n.tr("command.general.the.arguments.must.be.a.json.object")
        }
        return toolReply(service.id, parts[1], object)
    }

    func loginCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        guard let service = arguments.first?.lowercased() else {
            return hooks.chatGPT("status", nil) + "\n" + (input.name == "login" ? CoreL10n.tr("command.general.usage.login.chatgpt.model") : CoreL10n.tr("command.general.usage.logout.chatgpt"))
        }
        guard ["chatgpt", "openai"].contains(service) else {
            return CoreL10n.tr("command.general.only.chatgpt.has.a.sign.in.keys")
        }
        return hooks.chatGPT(input.name, arguments.count > 1 ? arguments[1] : nil)
    }

    func restartCommand(_ input: CommandInput) -> String {
        switch hooks.restart() {
        case let .success(text):
            return text
        case let .failure(error):
            return CoreL10n.tr("command.general.couldn.t.restart", CoreL10n.argument(error.localizedMessage))
        }
    }
}
