import Foundation

extension ClientServer {
    func memoryCommand(_ input: CommandInput) -> String {
        let id = input.id
        guard let memory else {
            return CoreL10n.tr("command.memory.memory.is.not.available")
        }
        switch input.arguments.first?.lowercased() {
        case "review":
            return toolReply("memory", "review_memory", [:])
        case "clear":
            guard input.arguments.count == 2, input.arguments[1].lowercased() == "confirm" else {
                return CoreL10n.tr("command.memory.this.erases.all.memories.and.past.conversations", CoreL10n.argument(memory.all.count))
            }
            memory.clear()
            return CoreL10n.tr("command.memory.the.memory.is.empty")
        default:
            break
        }
        let items = memory.all.sorted { $0.updated > $1.updated }
        let search = memory.index.flatMap { $0.embedder.map { CoreL10n.tr("command.memory.search.by.meaning.and.words", CoreL10n.argument($0.model)) } } ?? CoreL10n.tr("command.memory.search.by.words")
        return items.isEmpty ? CoreL10n.tr("command.memory.i.don.t.remember.anything.about.you") : items.map { "#\($0.id) \($0.text)" }.joined(separator: "\n") + "\n\n\(search) Remove one with /forget <id>."
    }

    func recallCommand(_ input: CommandInput) -> String {
        let rest = input.rest
        guard let memory, !rest.isEmpty else {
            return CoreL10n.tr("command.memory.usage.recall.question.e.g.recall.what")
        }
        let hits = memory.search(rest, limit: 5)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let turns = memory.searchConversations(rest, limit: 3)
        var lines = hits.map { "#\($0.id) \($0.text)" }
        if !turns.isEmpty {
            lines.append("")
            lines.append(CoreL10n.tr("command.memory.past.conversations"))
            lines += turns.map { "\(formatter.string(from: $0.date)): “\($0.user.prefix(160))” → “\($0.reply.prefix(200))”" }
        }
        return lines.isEmpty ? CoreL10n.tr("command.memory.nothing.in.the.memory.matches") : lines.joined(separator: "\n")
    }

    func rememberCommand(_ input: CommandInput) -> String {
        let rest = input.rest
        guard let memory, !rest.isEmpty else {
            return CoreL10n.tr("command.memory.usage.remember.something.about.you.e.g")
        }
        switch memory.remember(rest, kind: .fact, source: "command") {
        case let .success(item):
            return CoreL10n.tr("command.memory.remembered", CoreL10n.argument(item.id), CoreL10n.argument(item.text))
        case let .failure(error):
            return CoreL10n.tr("command.memory.couldn.t.remember.that", CoreL10n.argument(error.localizedMessage))
        }
    }

    func forgetCommand(_ input: CommandInput) -> String {
        let id = input.id
        guard let memory, let id else {
            return CoreL10n.tr("command.memory.usage.forget.memory.id.see.memory")
        }
        guard memory.forget(id: id) else {
            return CoreL10n.tr("command.memory.no.memory", CoreL10n.argument(id))
        }
        journal.log("memory", "forgot #\(id) by command")
        return CoreL10n.tr("command.memory.forgot", CoreL10n.argument(id))
    }
}
