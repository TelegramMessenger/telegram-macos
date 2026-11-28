import Foundation

extension ClientServer {
    func hooksCommand(_ input: CommandInput) -> String {
        guard let appHooks else {
            return CoreL10n.tr("command.hook.hooks.are.not.available")
        }
        let arguments = input.arguments
        guard let verb = arguments.first?.lowercased() else {
            let all = appHooks.all
            guard !all.isEmpty else {
                return CoreL10n.tr("command.hook.no.hooks.ask.the.assistant.e.g")
            }
            return all.map { hook in
                let chats = hook.chats.map { CoreL10n.tr("common.chat.count", $0.count) } ?? CoreL10n.tr("command.hook.every.chat")
                let state = hook.paused ? CoreL10n.status("paused") : CoreL10n.tr("common.run.count", hook.runs)
                return "#\(hook.id) \(hook.event.rawValue) · \(hook.title) · \(chats) · \(state)"
            }.joined(separator: "\n")
        }
        guard arguments.count == 2, let id = Int(arguments[1]) else {
            return CoreL10n.tr("command.hook.usage.hooks.hooks.pause.resume.remove.id")
        }
        switch verb {
        case "pause", "resume":
            switch appHooks.pause(id: id, paused: verb == "pause") {
            case let .success(hook):
                return CoreL10n.tr("command.hook.is", CoreL10n.argument(hook.id), CoreL10n.argument(hook.title), CoreL10n.argument(CoreL10n.status(hook.paused ? "paused" : "running again")))
            case let .failure(error):
                return error.localizedMessage
            }
        case "remove":
            return appHooks.remove(id: id) ? CoreL10n.tr("command.hook.removed.hook", CoreL10n.argument(id)) : CoreL10n.tr("command.hook.there.is.no.hook", CoreL10n.argument(id))
        default:
            return CoreL10n.tr("command.hook.usage.hooks.hooks.pause.resume.remove.id")
        }
    }
}
