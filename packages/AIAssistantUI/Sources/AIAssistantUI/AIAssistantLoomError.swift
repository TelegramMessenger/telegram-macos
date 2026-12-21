import Foundation
import LocalAgent
import LoomCore

extension LocalAgentError {
    var loomValue: Value {
        switch self {
        case .unavailable: return .record(["kind": .string("unavailable")])
        case .stopped: return .record(["kind": .string("stopped")])
        case let .transport(message): return .record(["kind": .string("transport"), "message": .string(message)])
        case let .agent(message): return .record(["kind": .string("agent"), "message": .string(message)])
        }
    }
}

extension LocalAgentAvatar {
    init?(loom value: Value) {
        guard case let .record(fields) = value, let emoji = fields["emoji"]?.asString, !emoji.isEmpty else { return nil }
        self.init(emoji: emoji, palette: fields["palette"]?.asInt ?? 0, shape: fields["shape"]?.asInt ?? 0)
    }
    var loomValue: Value { .record(["emoji": .string(emoji), "palette": .int(palette), "shape": .int(shape)]) }
}

extension LocalAgentCustomAgent {
    init?(loom value: Value) {
        guard case let .record(fields) = value, let id = fields["id"]?.asInt, let name = fields["name"]?.asString else { return nil }
        self.init(id: id, name: name, instructions: fields["instructions"]?.asString ?? "", speed: fields["speed"]?.asString ?? "auto", created: fields["created"]?.asDouble.map { Date(timeIntervalSince1970: $0) }, avatar: fields["avatar"].flatMap { LocalAgentAvatar(loom: $0) }, role: fields["role"]?.asString ?? "", routines: fields["routines"]?.asInt ?? 0)
    }
    var loomValue: Value {
        var fields: [String: Value] = ["id": .int(id), "name": .string(name), "instructions": .string(instructions), "speed": .string(speed), "avatar": avatar.loomValue, "role": .string(role), "routines": .int(routines)]
        if let created { fields["created"] = .double(created.timeIntervalSince1970) }
        return .record(fields)
    }
}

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
    static func chatIds(_ value: Value) -> [Int64]? {
        value.asList?.compactMap { if case let .record(f) = $0 { return f["id"]?.asInt.map(Int64.init) }; return $0.asInt.map(Int64.init) }
    }
    func loomState(titles: [Int64: String]) -> [String: Value] {
        var state: [String: Value] = ["routine": loomValue, "name": .string(title)]
        switch self {
        case let .automation(a): state["instructions"] = .string(a.instructions); state["everyMinutes"] = .int(a.everyMinutes); state["nextRun"] = .double(a.nextRun?.timeIntervalSince1970 ?? 0)
        case let .hook(h): state["instructions"] = .string(h.instructions); state["chats"] = .list((h.chats ?? []).map { .record(["id": .int(Int($0)), "title": .string(titles[$0] ?? "")]) })
        }
        return state
    }
    var loomValue: Value {
        switch self {
        case let .automation(a): return .record(["kind": .string(a.kind.rawValue), "id": .int(a.id), "title": .string(a.title), "instructions": .string(a.instructions), "everyMinutes": .int(a.everyMinutes), "paused": .bool(a.paused), "nextRun": a.nextRun.map { .double($0.timeIntervalSince1970) } ?? .null, "lastResult": a.lastResult.map(Value.string) ?? .null, "chatKey": .string(a.chatKey), "agent": a.agent.map(Value.int) ?? .null])
        case let .hook(h): return .record(["kind": .string("hook"), "id": .int(h.id), "event": .string(h.event), "title": .string(h.title), "instructions": .string(h.instructions), "chats": h.chats.map { .list($0.map { .int(Int($0)) }) } ?? .null, "paused": .bool(h.paused), "runs": .int(h.runs), "agent": h.agent.map(Value.int) ?? .null, "lastRun": h.lastRun.map { .double($0.timeIntervalSince1970) } ?? .null])
        }
    }
    init?(loom value: Value) {
        guard case let .record(f) = value, let id = f["id"]?.asInt, let kind = f["kind"]?.asString else { return nil }
        let agent = f["agent"]?.asInt, date: (String) -> Date? = { f[$0]?.asDouble.map { Date(timeIntervalSince1970: $0) } }
        if kind == "hook" { self = .hook(LocalAgentHook(id: id, event: f["event"]?.asString ?? "", title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", chats: Self.chatIds(f["chats"] ?? .null), paused: f["paused"]?.isTruthy ?? false, runs: f["runs"]?.asInt ?? 0, agent: agent, lastRun: date("lastRun"))) }
        else if let kind = LocalAgentAutomation.Kind(rawValue: kind) { self = .automation(LocalAgentAutomation(id: id, kind: kind, title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", everyMinutes: f["everyMinutes"]?.asInt ?? 0, paused: f["paused"]?.isTruthy ?? false, nextRun: date("nextRun"), lastResult: f["lastResult"]?.asString, chatKey: f["chatKey"]?.asString ?? "", agent: agent)) }
        else { return nil }
    }
}
