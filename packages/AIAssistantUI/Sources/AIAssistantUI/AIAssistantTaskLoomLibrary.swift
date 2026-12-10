import DocumentXPC
import Foundation
import LocalAgent
import LoomCore
import LoomTelegram
import SwiftSignalKit

enum AIAssistantTaskLoomLibrary {
    static func make(task: LocalAgentTask) -> LoomLibraries {
        let libraries = contentLibraries()
        let service = AIAssistantService.shared
        let id = task.id
        let stopRequest = StopRequest()
        libraries.implementSource("ai.taskDetail") { args, _, update in
            let revision = args.first ?? .int(0)
            let request = (service.perform { $0.taskDetail(id: id) } |> deliverOnMainQueue).start(next: { detail in
                update(reply(revision: revision, detail: detail, now: Int(Date().timeIntervalSince1970)))
            }, error: { error in
                update(reply(revision: revision, detail: nil, error: error, now: 0))
            })
            return { request.dispose() }
        }
        libraries.implementAction("ai.stopTask") { args, call in
            guard let event = args.first?.asString else { return }
            stopRequest.disposable.set((service.perform { $0.stopTask(id: id) } |> deliverOnMainQueue).start(error: { error in
                call.send(event, [value(for: error)])
            }, completed: {
                call.send(event, [.null])
            }))
        }
        return libraries
    }

    static func contentLibraries() -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let markdown = TaskMarkdown()
        libraries.implementSource("ai.taskMarkdown") { args, _, update in
            markdown.subscribe(args.first?.asList?.map(\.text) ?? [], update: update)
        }
        return libraries
    }

    static func value(for task: LocalAgentTask) -> Value {
        .record([
            "id": .int(task.id),
            "title": .string(task.title),
            "status": .string(task.status.rawValue),
            "seconds": .int(task.seconds),
            "chat": .string(task.chat),
            "result": task.result.map(Value.string) ?? .null,
        ])
    }

    static func task(from result: Value) -> LocalAgentTask? {
        guard case let .record(fields) = result,
              let id = fields["id"]?.asInt,
              let title = fields["title"]?.asString,
              let status = fields["status"]?.asString.flatMap(LocalAgentTask.Status.init(rawValue:)),
              let seconds = fields["seconds"]?.asInt,
              let chat = fields["chat"]?.asString else { return nil }
        return LocalAgentTask(id: id, title: title, status: status, seconds: seconds, chat: chat, result: fields["result"]?.asString)
    }

    static func reply(revision: Value, detail: LocalAgentTaskDetail?, error: LocalAgentError? = nil, now: Int) -> Value {
        .record([
            "revision": revision,
            "detail": detail.map { detail in
                .record([
                    "task": value(for: detail.task),
                    "prompt": .string(detail.prompt),
                    "started": timestamp(detail.started),
                    "ended": detail.ended.map(timestamp) ?? .null,
                    "now": .int(now),
                    "attempts": .int(detail.attempts),
                    "transcript": .list(detail.transcript.map { entry in
                        .record([
                            "kind": .string(entry.kind.rawValue),
                            "emoji": .string(entry.emoji),
                            "title": .string(entry.title),
                            "text": .string(entry.text),
                            "started": timestamp(entry.started),
                            "ended": entry.ended.map(timestamp) ?? .null,
                            "seconds": entry.seconds.map(Value.int) ?? .null,
                        ])
                    }),
                ])
            } ?? .null,
            "error": error.map { value(for: $0) } ?? .null,
        ])
    }

    private static func value(for error: LocalAgentError) -> Value {
        switch error {
        case .unavailable:
            return .record(["kind": .string("unavailable")])
        case let .transport(message):
            return .record(["kind": .string("transport"), "message": .string(message)])
        case let .agent(message):
            return .record(["kind": .string("agent"), "message": .string(message)])
        case .stopped:
            return .record(["kind": .string("stopped")])
        }
    }

    private static func timestamp(_ date: Date) -> Value {
        .int(Int(date.timeIntervalSince1970))
    }

    private final class StopRequest {
        let disposable = MetaDisposable()

        deinit {
            disposable.dispose()
        }
    }

    private final class TaskMarkdown {
        private var completed: [String: Value] = [:]
        private var subscription = UUID()

        func subscribe(_ inputs: [String], update: @escaping (Value) -> Void) -> () -> Void {
            let positions = Dictionary(grouping: inputs.indices.filter { !inputs[$0].isEmpty }) { inputs[$0] }
            completed = completed.filter { positions[$0.key] != nil }
            var values = inputs.map { completed[$0] ?? AIAssistantAutomationLoomLibrary.literalMarkdown($0) }
            var requests: [DocumentCancellation] = []
            let subscription = UUID()
            self.subscription = subscription
            for (text, indices) in positions where completed[text] == nil {
                let placeholder = values[indices[0]]
                if let request = AIAssistantAutomationLoomLibrary.parseMarkdown(text, completion: { [weak self] result in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.subscription == subscription else { return }
                        let value = result ?? placeholder
                        self.completed[text] = value
                        if value != placeholder {
                            for index in indices { values[index] = value }
                            update(.list(values))
                        }
                    }
                }) {
                    requests.append(request)
                }
            }
            update(.list(values))
            return { [weak self] in
                self?.subscription = UUID()
                requests.forEach { $0.cancel() }
            }
        }
    }
}
