import Foundation

extension ClientServer {
    func tasksCommand(_ input: CommandInput) -> String {
        guard let tasks else {
            return CoreL10n.tr("command.automation.background.tasks.are.not.available")
        }
        let all = tasks.all.reversed().prefix(20)
        return all.isEmpty ? CoreL10n.tr("command.automation.no.background.tasks") : all.map { "#\($0.id) \(CoreL10n.status($0.status.rawValue)): \($0.title)" }.joined(separator: "\n")
    }

    func stopCommand(_ input: CommandInput) -> String {
        let id = input.id
        guard let tasks, let id else {
            return CoreL10n.tr("command.automation.usage.stop.task.id.see.tasks")
        }
        switch tasks.stop(id: id) {
        case let .success(task):
            return CoreL10n.tr("command.automation.stopped", CoreL10n.argument(task.id), CoreL10n.argument(task.title))
        case let .failure(error):
            return error.localizedMessage
        }
    }

    func automationsCommand(_ input: CommandInput) -> String {
        guard let automations else {
            return CoreL10n.tr("command.automation.automations.are.not.available")
        }
        return automations.all.isEmpty ? CoreL10n.tr("command.automation.no.automations") : automations.all.map { item in
            let when = item.paused ? CoreL10n.status("paused") : CoreL10n.tr("command.automation.next", CoreL10n.argument(DateFormatter.localizedString(from: item.nextRun, dateStyle: .short, timeStyle: .short)))
            return "#\(item.id) \(item.title) (\(when))"
        }.joined(separator: "\n")
    }

    func pauseCommand(_ input: CommandInput) -> String {
        let name = input.name
        let id = input.id
        guard let automations, let id else {
            return CoreL10n.tr("command.automation.usage.automation.id.see.automations", CoreL10n.argument(name))
        }
        let done = name == "cancel" ? automations.remove(id: id) : automations.setPaused(id: id, name == "pause")
        return done ? CoreL10n.tr("command.automation.changed", CoreL10n.argument(id), CoreL10n.argument(CoreL10n.status(name == "cancel" ? "removed" : name == "pause" ? "paused" : "resumed"))) : CoreL10n.tr("command.automation.no.automation", CoreL10n.argument(id))
    }

    func agentsCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        guard let agents else {
            return CoreL10n.tr("command.automation.custom.agents.are.not.available")
        }
        if arguments.first?.lowercased() == "remove", arguments.count > 1 {
            return toolReply("tasks", "remove_agent", ["agent": arguments.dropFirst().joined(separator: " ")])
        }
        return agents.all.isEmpty ? CoreL10n.tr("command.automation.no.custom.agents.ask.create.an.agent") : agents.all.map { "#\($0.id) \($0.name)" }.joined(separator: "\n") + CoreL10n.tr("command.agents.talk")
    }

    func askCommand(_ input: CommandInput) -> String {
        let arguments = input.arguments
        let rest = input.rest
        guard arguments.count > 1 else {
            return CoreL10n.tr("command.automation.usage.ask.agent.message.see.agents")
        }
        return toolReply("tasks", "ask_agent", ["agent": arguments[0], "message": rest.dropFirst(arguments[0].count).trimmingCharacters(in: .whitespaces)])
    }
}
