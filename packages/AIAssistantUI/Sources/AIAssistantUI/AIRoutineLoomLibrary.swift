import Cocoa
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LocalAgent

public enum AIRoutineLoomLibrary {
    static let repeatChoices: [Int] = [0, 60, 120, 360, 720, 1440, 10080]
    static let watchChoices: [Int] = [1, 5, 15, 30, 60, 180, 1440]

    public static func install(_ libraries: LoomLibraries) {
        libraries.implement("ai.routineEvery") { args in
            return .string(AIRoutineText.every(args.first?.asInt ?? 0))
        }
        libraries.implement("ai.routineIntervals") { args in
            return .list(intervals(kind: args.first?.text ?? "", current: args.count > 1 ? args[1].asInt : nil).map { minutes in
                .record(["title": .string(AIRoutineText.every(minutes)), "id": .int(minutes)])
            })
        }
        libraries.implementAction("ai.pickChat") { args, call in
            guard let event = args.first?.text, let screen = screen(call), let context = screen.account as? any AccountContextProtocol else { return }
            AIAssistantChatContents.pickChat?(context, bestWindow(context, screen), { peerId in
                let id = peerId.toInt64()
                _ = (AIRoutineChatTitles(context: context, ids: [id]) |> deliverOnMainQueue).start(next: { titles in
                    call.send(event, [.record(["id": .int(Int(id)), "title": .string(titles[id] ?? "")])])
                })
            })
        }
        libraries.implementAction("ai.saveRoutine") { args, call in
            guard args.count == 7, let routine = LocalAgentRoutine(loom: args[1]) else { return }
            let event = args[0].text
            let request = save(routine, title: args[2].text, instructions: args[3].text, everyMinutes: args[4].asInt ?? 0, nextRun: args[5].asDouble ?? 0, chats: args[6])
            _ = (request |> deliverOnMainQueue).start(next: { saved in
                call.send(event, [.string(""), saved.loomValue(display: AIRoutineText.title(saved))])
            }, error: { error in
                call.send(event, [.string(AIAssistantChatContents.describe(error)), .null])
            })
        }
    }

    static func intervals(kind: String, current: Int?) -> [Int] {
        let choices = kind == "watch" ? watchChoices : repeatChoices
        guard let current, !choices.contains(current) else { return choices }
        return (choices + [current]).sorted()
    }

    static func save(_ routine: LocalAgentRoutine, title: String, instructions: String, everyMinutes: Int, nextRun: Double, chats: Value) -> Signal<LocalAgentRoutine, LocalAgentError> {
        let service = AIAssistantService.shared
        switch routine {
        case let .automation(automation):
            let every = everyMinutes != automation.everyMinutes ? everyMinutes : nil
            let original = automation.nextRun?.timeIntervalSince1970 ?? 0
            let at = nextRun > 0 && abs(nextRun - original) >= 0.001 ? Date(timeIntervalSince1970: nextRun) : nil
            return service.perform { client in
                client.updateAutomation(id: automation.id, title: title != automation.title ? title : nil, instructions: instructions != automation.instructions ? instructions : nil, everyMinutes: every, at: at).map { LocalAgentRoutine.automation($0) }
            }
        case let .hook(hook):
            let ids = chatIds(chats)
            let changed: [Int64]?? = ids != hook.chats ? .some(ids) : nil
            return service.perform { client in
                client.updateHook(id: hook.id, title: title != hook.title ? title : nil, instructions: instructions != hook.instructions ? instructions : nil, chats: changed).map { LocalAgentRoutine.hook($0) }
            }
        }
    }

    static func chatIds(_ value: Value) -> [Int64]? {
        guard let list = value.asList else { return nil }
        return list.compactMap { item in
            if case let .record(fields) = item {
                return fields["id"]?.asInt.map(Int64.init)
            }
            return item.asInt.map(Int64.init)
        }
    }

    private static func screen(_ call: LoomCall) -> LoomScreenController? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
    }
}

extension LocalAgentRoutine {
    func loomState(titles: [Int64: String]) -> [String: Value] {
        var state: [String: Value] = ["routine": loomValue(display: AIRoutineText.title(self)), "name": .string(title)]
        switch self {
        case let .automation(automation):
            state["instructions"] = .string(automation.instructions)
            state["everyMinutes"] = .int(automation.everyMinutes)
            state["nextRun"] = .double(automation.nextRun?.timeIntervalSince1970 ?? 0)
        case let .hook(hook):
            state["instructions"] = .string(hook.instructions)
            state["allChats"] = .bool(hook.chats == nil)
            state["chats"] = .list((hook.chats ?? []).map { id in
                .record(["id": .int(Int(id)), "title": .string(titles[id] ?? "")])
            })
        }
        return state
    }

    func loomValue(display: String) -> Value {
        switch self {
        case let .automation(a):
            return .record([
                "kind": .string(a.kind.rawValue), "id": .int(a.id), "title": .string(a.title), "instructions": .string(a.instructions),
                "everyMinutes": .int(a.everyMinutes), "paused": .bool(a.paused), "nextRun": a.nextRun.map { .double($0.timeIntervalSince1970) } ?? .null,
                "lastResult": a.lastResult.map { .string($0) } ?? .null, "chatKey": .string(a.chatKey), "agent": a.agent.map { .int($0) } ?? .null,
                "display": .string(display),
            ])
        case let .hook(h):
            return .record([
                "kind": .string("hook"), "id": .int(h.id), "event": .string(h.event), "title": .string(h.title), "instructions": .string(h.instructions),
                "chats": h.chats.map { .list($0.map { .int(Int($0)) }) } ?? .null, "paused": .bool(h.paused), "runs": .int(h.runs),
                "agent": h.agent.map { .int($0) } ?? .null, "lastRun": h.lastRun.map { .double($0.timeIntervalSince1970) } ?? .null,
                "display": .string(display),
            ])
        }
    }

    init?(loom value: Value) {
        guard case let .record(f) = value, let id = f["id"]?.asInt, let kind = f["kind"]?.asString else { return nil }
        let agent = f["agent"]?.asInt
        let date: (String) -> Date? = { key in f[key]?.asDouble.map { Date(timeIntervalSince1970: $0) } }
        if kind == "hook" {
            self = .hook(LocalAgentHook(id: id, event: f["event"]?.asString ?? "", title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", chats: AIRoutineLoomLibrary.chatIds(f["chats"] ?? .null), paused: f["paused"]?.isTruthy ?? false, runs: f["runs"]?.asInt ?? 0, agent: agent, lastRun: date("lastRun")))
        } else if let kind = LocalAgentAutomation.Kind(rawValue: kind) {
            self = .automation(LocalAgentAutomation(id: id, kind: kind, title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", everyMinutes: f["everyMinutes"]?.asInt ?? 0, paused: f["paused"]?.isTruthy ?? false, nextRun: date("nextRun"), lastResult: f["lastResult"]?.asString, chatKey: f["chatKey"]?.asString ?? "", agent: agent))
        } else {
            return nil
        }
    }
}
