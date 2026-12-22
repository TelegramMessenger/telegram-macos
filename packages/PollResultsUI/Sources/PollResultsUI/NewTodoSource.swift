import Foundation
import InputDataUI
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore

public enum NewTodoSourceType: Equatable {
    case create
    case edit(Message, taskId: Int32?)
    case addOption(Message)
}

public extension NewTodoSourceType {
    func modal(_ interaction: any NewPollChatInteraction) -> LoomScreenModal? {
        var state: [String: Value] = [:]
        switch self {
        case .create:
            break
        case let .edit(message, _), let .addOption(message):
            guard let media = message.media.compactMap({ $0 as? TelegramMediaTodo }).first else { return nil }
            let tasks: [Value] = media.items.map { item in
                ["text": .string(item.text), "entities": LoomInputRichText.records(item.entities, associatedMedia: message.associatedMedia), "taskId": .int(Int(item.id))]
            }
            var draft: LoomRecord = [
                "peerId": .string(String(message.id.peerId.toInt64())), "id": .int(Int(message.id.id)),
                "title": .string(media.text), "titleEntities": LoomInputRichText.records(media.textEntities, associatedMedia: message.associatedMedia),
                "tasks": .list(tasks), "othersCanComplete": .bool(media.flags.contains(.othersCanComplete)),
                "othersCanAdd": .bool(media.flags.contains(.othersCanAppend))
            ]
            switch message.id.namespace {
            case Namespaces.Message.ScheduledCloud: draft["collection"] = "scheduled"
            case Namespaces.Message.QuickReplyCloud: draft["collection"] = "quickReply"
            default: draft["collection"] = "history"
            }
            if case let .edit(_, taskId) = self {
                draft["mode"] = "edit"
                draft["focusedTaskId"] = taskId.map { .int(Int($0)) } ?? .null
            } else {
                draft["mode"] = "append"
            }
            state["original"] = .record(draft)
        }
        guard case .create = self else { return LoomScreens.modal("poll.newtodo", context: interaction.pollContext, state: state) }
        return LoomScreens.modal("poll.newtodo", context: interaction.pollContext, native: ["rewrite": ChecklistRewrite(interaction)], onResult: { value in
            guard case let .record(fields) = value, let title = fields["title"]?.asString, let tasks = fields["tasks"]?.asList else { return }
            let items = tasks.enumerated().compactMap { index, task -> TelegramMediaTodo.Item? in
                guard case let .record(item) = task, let text = item["text"]?.asString else { return nil }
                return .init(text: text, entities: LoomInputRichText.messageEntities(text, item["entities"]), id: Int32(index + 1))
            }
            var flags: TelegramMediaTodo.Flags = []
            if fields["othersCanComplete"]?.isTruthy == true { flags.insert(.othersCanComplete) }
            if fields["othersCanAdd"]?.isTruthy == true { flags.insert(.othersCanAppend) }
            let media = TelegramMediaTodo(flags: flags, text: title, textEntities: LoomInputRichText.messageEntities(title, fields["titleEntities"]), items: items, completions: [])
            interaction.sendPollMedias([media], ChatTextInputState(), false, nil, false, nil, false, nil, false)
        })
    }
}

private final class ChecklistRewrite: LoomScreenLibrary {
    private let interaction: any NewPollChatInteraction
    private var pending: (id: UUID, request: MetaDisposable, removeGlow: (() -> Void)?)?

    init(_ interaction: any NewPollChatInteraction) { self.interaction = interaction }
    deinit { cancel() }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            guard let self, let screen else { return }
            if case let .record(draft) = value { run(draft, screen: screen) } else { cancel() }
        }
    }

    private func cancel() {
        guard let pending else { return }
        self.pending = nil
        pending.request.dispose()
        pending.removeGlow?()
    }

    private func run(_ data: LoomRecord, screen: LoomScreenController) {
        cancel()
        let reply: (Value) -> Void = { [weak screen] result in
            DispatchQueue.main.async { [weak screen] in _ = screen?.handle("rewriteFinished", [result]) }
        }
        guard let title = data["title"]?.asString, let tasks = data["tasks"]?.asList,
              LoomInputRichText.messageEntities(title, data["titleEntities"]).isEmpty else { return reply(.null) }
        let options = tasks.compactMap { task -> String? in
            guard case let .record(fields) = task, let text = fields["text"]?.asString,
                  LoomInputRichText.messageEntities(text, fields["entities"]).isEmpty else { return nil }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let payload = PollAgentPayload(kind: "checklist", question: title.trimmingCharacters(in: .whitespacesAndNewlines), options: options, questionLimit: data["titleLimit"]?.asInt ?? 32, optionLimit: data["taskTextLimit"]?.asInt ?? 64)
        guard options.count == tasks.count, let encoded = payload.encoded,
              let signal = PollResultsHooks.shared.agentRewrite?(interaction.pollContext.peerId.toInt64(), interaction.pollPeerId, encoded) else {
            reply(.null)
            return
        }

        let id = UUID()
        let request = MetaDisposable()
        let removeGlow: (() -> Void)?
        if let view = screen.loomView, let card = view.element(id: "titleCard"),
           case let rect = view.rect(of: card), rect.width > 0, view.visibleRect.contains(rect) {
            removeGlow = PollResultsHooks.shared.agentGlow?(view, rect, 10)
        } else {
            removeGlow = nil
        }
        pending = (id, request, removeGlow)
        let finish: (Value) -> Void = { [weak self] result in
            guard let self, self.pending?.id == id else { return }
            self.cancel()
            reply(result)
        }
        request.set((signal |> take(1) |> deliverOnMainQueue).start(next: { text in
            guard text != encoded, let rewritten = payload.decode(text) else {
                finish(.null)
                return
            }
            finish(.record(["title": .string(rewritten.question), "tasks": .list(rewritten.options.map(Value.string))]))
        }, completed: {
            finish(.null)
        }))
    }
}
