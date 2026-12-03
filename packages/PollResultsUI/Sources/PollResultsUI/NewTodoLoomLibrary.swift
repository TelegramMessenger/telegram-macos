import Cocoa
import InputTextView
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum NewTodoSourceType: Equatable {
    case create
    case edit(Message, taskId: Int32?)
    case addOption(Message)
}

enum NewTodoLoomLibrary {
    enum Mode: String {
        case create
        case edit
        case append
    }

    static func initialData(context: any AccountContextProtocol, mode: Mode, media: TelegramMediaTodo?, taskId: Int32? = nil, associatedMedia: [MediaId: Media] = [:]) -> LoomRecord {
        let taskLimit = max(0, Int(context.appConfiguration.getGeneralValue("todo_items_max", orElse: 30)))
        let titleLimit: Int32 = context.appConfiguration.getGeneralValue("todo_title_length_max", orElse: 32)
        let taskTextLimit: Int32 = context.appConfiguration.getGeneralValue("todo_item_length_max", orElse: 64)
        let existing: [TelegramMediaTodo.Item] = media?.items ?? []
        var tasks: [Value] = existing.enumerated().map { i, item in
            .record([
                "id": .string("task.\(i + 1)"),
                "text": .string(item.text),
                "entities": LoomRichText.records(item.entities, associatedMedia: associatedMedia),
                "enabled": .bool(mode != .append),
                "taskId": .int(Int(item.id))
            ])
        }
        var focus: Value = .null
        if let taskId, let index = media?.items.firstIndex(where: { $0.id == taskId }) {
            focus = .string("task.\(index + 1)")
        }
        if mode != .edit, tasks.count < taskLimit {
            let id = "task.\(tasks.count + 1)"
            tasks.append(.record(["id": .string(id), "text": .string(""), "entities": .list([]), "enabled": .bool(true), "taskId": .null]))
            if mode == .append {
                focus = .string(id)
            }
        }
        return [
            "ready": .bool(true),
            "mode": .string(mode.rawValue),
            "title": .string(media?.text ?? ""),
            "titleEntities": LoomRichText.records(media?.textEntities ?? [], associatedMedia: associatedMedia),
            "tasks": .list(tasks),
            "titleLimit": .int(Int(titleLimit)),
            "taskTextLimit": .int(Int(taskTextLimit)),
            "taskLimit": .int(taskLimit),
            "othersCanComplete": .bool(media?.flags.contains(.othersCanComplete) ?? true),
            "othersCanAdd": .bool(media?.flags.contains(.othersCanAppend) ?? true),
            "premium": .bool(context.isPremium),
            "focus": focus
        ]
    }

    static func pasteTasks(_ text: String, limit: Int, length: Int) -> [String] {
        text.components(separatedBy: .newlines).prefix(max(0, limit)).map {
            String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max(0, length)))
        }.filter { !$0.isEmpty }
    }

    static func make(context: any AccountContextProtocol, chatInteraction: any NewPollChatInteraction, source: NewTodoSourceType) -> LoomLibraries? {
        let data: LoomRecord
        let original: TelegramMediaTodo?
        switch source {
        case .create:
            original = nil
            data = initialData(context: context, mode: .create, media: nil)
        case let .edit(message, taskId):
            guard let media = message.media.compactMap({ $0 as? TelegramMediaTodo }).first else { return nil }
            original = media
            data = initialData(context: context, mode: .edit, media: media, taskId: taskId, associatedMedia: message.associatedMedia)
        case let .addOption(message):
            guard let media = message.media.compactMap({ $0 as? TelegramMediaTodo }).first else { return nil }
            original = media
            data = initialData(context: context, mode: .append, media: media, associatedMedia: message.associatedMedia)
        }

        let session = NewTodoSession(context: context, chatInteraction: chatInteraction, source: source, original: original, data: data)
        let libraries = LoomLibraries([LoomTelegramLibraries.newTodo, LoomTelegramLibraries.newPoll])
        NewPollLoomLibrary.registerTextFilter(in: libraries)
        libraries.implementSource("newTodo.initialData") { _, _, update in
            update(.record(data))
            return {}
        }
        libraries.implementAction("newTodo.rewrite") { args, call in
            session.rewrite(event: args[0].text, draft: args[1], call: call)
        }
        libraries.implementAction("newTodo.cancelRewrite") { _, _ in
            session.cancelRewrite()
        }
        libraries.implement("newTodo.pasteTasks") { args in
            guard args.count >= 3 else { return .list([]) }
            return .list(pasteTasks(args[0].text, limit: args[1].asInt ?? 0, length: args[2].asInt ?? 0).map(Value.string))
        }
        libraries.implementAction("newTodo.save") { args, call in
            session.save(draft: args[1], replacement: args[2])
            call.send(args[0].text, [])
        }
        return libraries
    }
}

private final class NewTodoSession {
    private let context: any AccountContextProtocol
    private let chatInteraction: any NewPollChatInteraction
    private let source: NewTodoSourceType
    private let original: TelegramMediaTodo?
    private let data: LoomRecord
    private var pending: (id: UUID, request: MetaDisposable, removeGlow: (() -> Void)?)?

    init(context: any AccountContextProtocol, chatInteraction: any NewPollChatInteraction, source: NewTodoSourceType, original: TelegramMediaTodo?, data: LoomRecord) {
        self.context = context
        self.chatInteraction = chatInteraction
        self.source = source
        self.original = original
        self.data = data
    }

    deinit {
        cancelRewrite()
    }

    func cancelRewrite() {
        guard let pending else { return }
        self.pending = nil
        pending.request.dispose()
        pending.removeGlow?()
    }

    func rewrite(event: String, draft: Value, call: LoomCall) {
        guard case .create = source,
              case let .record(fields) = draft,
              let title = fields["title"]?.asString,
              let tasks = fields["tasks"]?.asList,
              LoomRichText.messageEntities(title, fields["titleEntities"]).isEmpty else {
            call.send(event, [.null])
            return
        }
        let options = tasks.compactMap { task -> String? in
            guard case let .record(fields) = task, let text = fields["text"]?.asString,
                  LoomRichText.messageEntities(text, fields["entities"]).isEmpty else { return nil }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let payload = PollAgentPayload(kind: "checklist", question: title.trimmingCharacters(in: .whitespacesAndNewlines), options: options, questionLimit: data["titleLimit"]?.asInt ?? 32, optionLimit: data["taskTextLimit"]?.asInt ?? 64)
        guard options.count == tasks.count, let encoded = payload.encoded,
              let signal = PollResultsHooks.shared.agentRewrite?(chatInteraction.pollPeerId, encoded) else {
            call.send(event, [.null])
            return
        }

        cancelRewrite()
        let id = UUID()
        let request = MetaDisposable()
        let removeGlow: (() -> Void)?
        if let view = call.origin as? LoomView, let layer = view.layer, let card = view.element(id: "titleCard"),
           case let rect = view.rect(of: card), rect.width > 0, view.visibleRect.contains(rect) {
            removeGlow = PollResultsHooks.shared.agentGlow?(layer, rect, 10)
        } else {
            removeGlow = nil
        }
        pending = (id, request, removeGlow)
        let finish: (Value) -> Void = { [weak self] result in
            guard let self, self.pending?.id == id else { return }
            self.cancelRewrite()
            call.send(event, [result])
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

    func save(draft: Value, replacement: Value) {
        guard case let .record(fields) = draft, let title = fields["title"]?.asString, let tasks = fields["tasks"]?.asList else { return }
        let rewritten: LoomRecord?
        if case .create = source, case let .record(values) = replacement {
            rewritten = values
        } else {
            rewritten = nil
        }
        let savedTitle = rewritten?["title"]?.asString ?? title
        let rewrittenTasks = rewritten?["tasks"]?.asList

        var usedIds = Set((original?.items ?? []).map(\.id))
        var nextId = max(0, usedIds.max() ?? 0)
        let items: [TelegramMediaTodo.Item] = tasks.enumerated().compactMap { index, task -> TelegramMediaTodo.Item? in
            guard case let .record(fields) = task, fields["enabled"]?.isTruthy == true,
                  let text = fields["text"]?.asString else { return nil }
            let id: Int32
            if let existing = fields["taskId"]?.asInt.flatMap(Int32.init(exactly:)), usedIds.contains(existing) {
                id = existing
            } else {
                repeat {
                    nextId = nextId == .max ? 1 : nextId + 1
                } while usedIds.contains(nextId)
                id = nextId
                usedIds.insert(id)
            }
            let value = rewrittenTasks.flatMap { $0.indices.contains(index) ? $0[index].asString : nil } ?? text
            return .init(text: value, entities: LoomRichText.messageEntities(value, fields["entities"]), id: id)
        }

        if case let .addOption(message) = source {
            _ = context.engine.messages.appendTodoMessageItems(messageId: message.id, items: items).start()
            return
        }

        var flags: TelegramMediaTodo.Flags = []
        if fields["othersCanComplete"]?.isTruthy == true {
            flags.insert(.othersCanComplete)
            if fields["othersCanAdd"]?.isTruthy == true {
                flags.insert(.othersCanAppend)
            }
        }
        let media = TelegramMediaTodo(flags: flags, text: savedTitle, textEntities: LoomRichText.messageEntities(savedTitle, fields["titleEntities"]), items: items, completions: [])
        switch source {
        case .create:
            chatInteraction.sendPollMedias([media], ChatTextInputState(), false, nil, false, nil, false, nil, false)
        case let .edit(message, _):
            context.account.pendingUpdateMessageManager.add(messageId: message.id, text: "", media: .update(.message(message: MessageReference(message), media: media)), entities: nil, richText: nil, inlineStickers: [:])
        case .addOption:
            break
        }
    }
}
