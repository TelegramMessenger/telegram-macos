import Foundation

final class ChatGoalTools {
    private let lock = NSLock()
    private var seen: [String] = []

    func note(_ progress: [String: Any]) {
        guard progress["type"] as? String == "tool", let tool = progress["tool"] as? String, !tool.isEmpty else {
            return
        }
        let label = (progress["label"] as? String).flatMap { $0.isEmpty || $0 == tool ? nil : String($0.prefix(80)) }
        let name = label.map { "\(tool) (\($0))" } ?? tool
        lock.lock()
        if seen.last != name {
            seen.append(name)
        }
        lock.unlock()
    }

    var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }
}

extension ChatGoals {
    static let temporaryRefusal = CoreL10n.tr("clientServer.Goals.goals.don.t.run.in.temporary.chats.start") //TODOLANG
}

extension ClientServer {
    func goalReply(_ command: GoalCommand, chat: String) -> String {
        guard let goals else {
            return CoreL10n.tr("clientServer.Goals.goals.aren.t.available.in.this.version.of") //TODOLANG
        }
        switch command {
        case .status:
            return goals.statusText(chat: chat)
        case .clear:
            guard let goal = goals.clear(chat: chat) else {
                return CoreL10n.tr("clientServer.Goals.no.goal.set") //TODOLANG
            }
            hooks.link()?.cancel(chat: goal.key)
            return CoreL10n.tr("clientServer.Goals.goal.cleared", CoreL10n.argument(goal.condition)) //TODOLANG
        case .resume:
            guard let goal = goals.resume(chat: chat) else {
                return goals.goal(chat: chat) == nil ? CoreL10n.tr("clientServer.Goals.no.goal.set") : CoreL10n.tr("clientServer.Goals.the.goal.is.already.running") //TODOLANG
            }
            goals.kickNow(chat: chat)
            return CoreL10n.tr("clientServer.Goals.goal.resumed", CoreL10n.argument(ChatGoals.short(goal.condition))) //TODOLANG
        case let .invalid(message):
            return message
        case .set:
            return CoreL10n.tr("clientServer.Goals.goals.need.the.agent.to.be.running") //TODOLANG
        }
    }

    func handleGoals(_ request: HTTPRequest, writer: SocketWriter) {
        guard let goals else {
            writer.respondJSON(status: 404, ["error": "goals are not available"])
            return
        }
        if request.method == "GET" {
            let chat = request.query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "chat" })?.value }
            if let chat {
                var body: [String: Any] = ["text": goals.statusText(chat: chat)]
                body["goal"] = goals.goal(chat: chat)?.json() ?? NSNull()
                body["last"] = goals.lastFinished(chat: chat)?.json() ?? NSNull()
                writer.respondJSON(status: 200, body)
            } else {
                writer.respondJSON(status: 200, ["goals": goals.active.map { $0.json() }])
            }
            return
        }
        guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let chat = ClientServer.chatId(object["chat"]), let action = object["action"] as? String else {
            writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"action\": \"clear\" | \"resume\"}"])
            return
        }
        switch action {
        case "clear":
            writer.respondJSON(status: 200, ["ok": true, "reply": goalReply(.clear, chat: chat)])
        case "resume":
            writer.respondJSON(status: 200, ["ok": true, "reply": goalReply(.resume, chat: chat)])
        default:
            writer.respondJSON(status: 400, ["error": "unknown action \(action)"])
        }
    }
}
