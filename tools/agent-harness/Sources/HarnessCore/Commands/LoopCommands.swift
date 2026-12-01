import Foundation

extension ClientServer {
    func loopCommand(_ input: CommandInput) -> String {
        guard let loops else {
            return CoreL10n.tr("loopCommands.loops.aren.t.available.in.this.mode") //TODOLANG
        }
        guard let chat = input.chat else {
            return CoreL10n.tr("loopCommands.loop.works.in.an.ai.chat.in.telegram") //TODOLANG
        }
        let agent = input.agent.flatMap { agents?.find($0) }
        if input.agent != nil, agent == nil {
            return CoreL10n.tr("loopCommands.this.agent.was.removed") //TODOLANG
        }
        switch LoopCommand.parse(input.rest) {
        case let .start(prompt, interval, note):
            switch loops.start(chat: chat, agent: agent?.id, session: agent?.chatKey ?? chat, prompt: prompt, interval: interval) {
            case let .success(loop):
                var lines = [CoreL10n.tr("loopCommands.loop.started", CoreL10n.argument(loop.id), CoreL10n.argument(loop.paceText), CoreL10n.argument(loop.title))] //TODOLANG
                if let note {
                    lines.append(note)
                }
                lines.append(loop.pace == .selfPaced ? CoreL10n.tr("loopCommands.the.first.run.starts.now.and.after.each") : CoreL10n.tr("loopCommands.the.first.run.starts.now.only.news.is")) //TODOLANG
                lines.append(CoreL10n.tr("loopCommands.stop.it.with.loop.stop.it.ends.by", CoreL10n.argument(loop.id))) //TODOLANG
                return lines.joined(separator: "\n")
            case let .failure(error):
                return error.localizedMessage
            }
        case .list:
            return ClientServer.loopList(loops.loops(chat: chat), running: loops.isRunning, now: Date())
        case let .stop(id):
            let current = loops.loops(chat: chat)
            if let id {
                guard let stopped = loops.stop(chat: chat, id: id) else {
                    return CoreL10n.tr("loopCommands.there.is.no.loop.in.this.chat", CoreL10n.argument(id)) + ClientServer.loopList(current, running: loops.isRunning, now: Date()) //TODOLANG
                }
                return CoreL10n.tr("loopCommands.loop.stopped", CoreL10n.argument(stopped.id), CoreL10n.argument(stopped.title)) //TODOLANG
            }
            guard current.count == 1, let only = current.first else {
                return current.isEmpty ? CoreL10n.tr("loopCommands.no.loops.run.in.this.chat") : CoreL10n.tr("loopCommands.which.one") + ClientServer.loopList(current, running: loops.isRunning, now: Date()) + CoreL10n.tr("loopCommands.use.loop.stop.id.or.loop.stop.all") //TODOLANG
            }
            loops.stop(chat: chat, id: only.id)
            return CoreL10n.tr("loopCommands.loop.stopped", CoreL10n.argument(only.id), CoreL10n.argument(only.title)) //TODOLANG
        case .stopAll:
            let stopped = loops.stopAll(chat: chat)
            return stopped.isEmpty ? CoreL10n.tr("loopCommands.no.loops.run.in.this.chat") : CoreL10n.tr("loopCommands.stopped", stopped.count) //TODOLANG
        case let .invalid(message):
            return message + "\n\n" + LoopCommand.usage
        }
    }

    static func loopList(_ loops: [ChatLoop], running: (Int) -> Bool, now: Date) -> String {
        guard !loops.isEmpty else {
            return CoreL10n.tr("loopCommands.no.loops.run.in.this.chat.prefix") + LoopCommand.usage //TODOLANG
        }
        let lines = loops.map { loop -> String in
            let next = running(loop.id) ? CoreL10n.tr("loopCommands.running.now") : "next " + ClientServer.relative(loop.nextRun, now: now) //TODOLANG
            let checked = loop.quiet > 0 ? CoreL10n.tr("loopCommands.nothing.new", CoreL10n.argument(loop.quiet)) : "" //TODOLANG
            return CoreL10n.tr("loopCommands.ran", CoreL10n.argument(loop.id), CoreL10n.argument(loop.paceText), CoreL10n.argument(loop.title), CoreL10n.argument(next), CoreL10n.argument(loop.runs), CoreL10n.argument(checked)) //TODOLANG
        }
        return ([CoreL10n.tr("loopCommands.loops.in.this.chat")] + lines).joined(separator: "\n") //TODOLANG
    }

    static func relative(_ date: Date, now: Date) -> String {
        let seconds = Int(date.timeIntervalSince(now).rounded())
        if seconds <= 0 {
            return CoreL10n.tr("loopCommands.any.moment") //TODOLANG
        }
        if seconds < 60 {
            return "in \(seconds) s" //TODOLANG
        }
        if seconds < 3600 {
            return "in \((seconds + 59) / 60) min" //TODOLANG
        }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? "in \(hours) h" : "in \(hours) h \(minutes) min" //TODOLANG
    }

    func handleLoops(_ request: HTTPRequest, writer: SocketWriter) {
        guard let loops else {
            writer.respondJSON(status: 404, ["error": "loops are not available"])
            return
        }
        if request.method == "GET" {
            let chat = request.query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "chat" })?.value }.flatMap(ClientServer.chatId)
            guard let chat else {
                writer.respondJSON(status: 400, ["error": "expected ?chat=<id>"])
                return
            }
            writer.respondJSON(status: 200, ["loops": loops.json(chat: chat)])
            return
        }
        guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let chat = ClientServer.chatId(object["chat"]) else {
            writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"id\": <loop> or \"all\": true}"])
            return
        }
        let stopped: [ChatLoop]
        if object["all"] as? Bool == true {
            stopped = loops.stopAll(chat: chat)
        } else if let id = (object["id"] as? NSNumber)?.intValue {
            stopped = loops.stop(chat: chat, id: id).map { [$0] } ?? []
        } else {
            writer.respondJSON(status: 400, ["error": "expected \"id\" or \"all\""])
            return
        }
        writer.respondJSON(status: 200, ["stopped": stopped.map(\.id)])
    }
}
