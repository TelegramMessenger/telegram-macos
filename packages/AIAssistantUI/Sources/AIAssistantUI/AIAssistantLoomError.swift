import Foundation
import LocalAgent
import LoomApp
import TelegramCoreBackend

extension LocalAgentTask {
    var loomValue: Value {
        .record(["id": .int(id), "title": .string(title), "status": .string(status.rawValue), "seconds": .int(seconds), "chat": .string(chat), "result": result.map(Value.string) ?? .null])
    }
    init?(loom value: Value) {
        guard case let .record(f) = value, let id = f["id"]?.asInt, let title = f["title"]?.asString, let status = f["status"]?.asString.flatMap(LocalAgentTask.Status.init(rawValue:)), let seconds = f["seconds"]?.asInt, let chat = f["chat"]?.asString else { return nil }
        self.init(id: id, title: title, status: status, seconds: seconds, chat: chat, result: f["result"]?.asString)
    }
}

extension LocalAgentAutomation {
    var loomState: [String: Value] {
        ["automation": .record(["id": .int(id), "kind": .string(kind.rawValue), "title": .string(title), "everyMinutes": .int(everyMinutes), "nextRun": nextRun.map { .double($0.timeIntervalSince1970) } ?? .null, "instructions": .string(instructions), "lastResult": .string(lastResult ?? "")]), "paused": .bool(paused)]
    }
}

extension LocalAgentRoutine {
    func loomState(titles: [Int64: String]) -> [String: Value] {
        var state: [String: Value] = ["routine": LoomAppDataAIAssistant.routineValue(self), "name": .string(title)]
        switch self {
        case let .automation(a): state["instructions"] = .string(a.instructions); state["everyMinutes"] = .int(a.everyMinutes); state["nextRun"] = .double(a.nextRun?.timeIntervalSince1970 ?? 0)
        case let .hook(h): state["instructions"] = .string(h.instructions); state["chats"] = .list((h.chats ?? []).map { .record(["id": .int(Int($0)), "title": .string(titles[$0] ?? "")]) })
        }
        return state
    }
}
