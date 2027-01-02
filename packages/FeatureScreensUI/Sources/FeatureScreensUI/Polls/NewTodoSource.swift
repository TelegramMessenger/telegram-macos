import ChatModeTypes
import Foundation
import InputDataUI
import InputView
import LoomApp
import TelegramCore
import TelegramContext

public final class ChecklistScreen: LoomBoundLibrary {
    private let interaction: any PollChatInteraction
    private let original: LoomRecord?, messageId: EngineMessage.Id?, opened: LoomRecord, appends: Bool
    private let rewrite = PollRewrite()
    struct Draft: Hashable { let message: EngineMessage.Id, appends: Bool }
    typealias Refused = [Draft: (fields: LoomRecord, opened: LoomRecord)]

    public init?(_ arguments: LoomScreenArguments) {
        guard let interaction: any PollChatInteraction = arguments.native("interaction"), let source: ChatTodoSource = arguments.native("source") else { return nil }
        self.interaction = interaction
        switch source {
        case .create: (original, messageId, opened, appends) = (nil, nil, [:], false)
        case let .edit(message, _), let .addOption(message):
            guard let media = message.media.compactMap({ $0 as? TelegramMediaTodo }).first else { return nil }
            if case .addOption = source { appends = true } else { appends = false }
            var draft = Self.record(media, message)
            draft["mode"] = .string(appends ? "append" : "edit")
            (opened, messageId) = (draft, message.id)
            if case let .edit(_, taskId?) = source { draft["focusedTaskId"] = .int(Int(taskId)) }
            let key = Draft(message: message.id, appends: appends)
            original = interaction.interactionContext.sessionDrafts?[Refused.self].removeValue(forKey: key).flatMap { Self.restored(draft, kept: $0.fields, opened: $0.opened, appends: key.appends) } ?? draft
        }
    }

    private static func record(_ media: TelegramMediaTodo, _ message: EngineMessage) -> LoomRecord {
        let tasks: [Value] = media.items.map { ["text": .string($0.text), "entities": ChatTextRecords.records($0.entities, associatedMedia: message.associatedMedia), "taskId": .int(Int($0.id))] }
        return ["title": .string(media.text), "titleEntities": ChatTextRecords.records(media.textEntities, associatedMedia: message.associatedMedia),
                "tasks": .list(tasks), "othersCanComplete": .bool(media.flags.contains(.othersCanComplete)), "othersCanAdd": .bool(media.flags.contains(.othersCanAppend))]
    }

    deinit { rewrite.cancel() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        if let original { screen.state["original"] = .record(original) }
    }

    public func attach(_ screen: LoomScreenController) {
        guard original == nil else { return }
        screen.onPublish = { [weak self, weak screen] value in
            guard let self, let screen else { return }
            guard case let .record(draft) = value else { return rewrite.cancel() }
            if draft["send"] == true { send(draft, screen) } else { rewrite.start(payload(draft), interaction: interaction, screen: screen, checklist: true) }
        }
    }

    private func send(_ fields: LoomRecord, _ screen: LoomScreenController) {
        guard let title = fields["title"]?.asString, let tasks = fields["tasks"]?.asList else { return }
        interaction.sendPoll(Self.checklist(title, Self.items(tasks, current: [], appends: false), fields), caption: ChatTextInputState()) { [weak screen] in
            screen?.onPublish = nil
            screen?.finish(.null)
        }
    }

    public func finish(_ result: Value) {
        guard let messageId, case let .record(draft) = result else { return }
        let context = interaction.interactionContext, engine = context.engine
        context.withChecklist(messageId) { [self] message, current in
            guard let fields = appends ? draft : Self.restored(Self.record(current, message), kept: draft, opened: opened, appends: false),
                  let title = fields["title"]?.asString, let tasks = fields["tasks"]?.asList else { return }
            let items = Self.items(tasks, current: current.items, appends: appends)
            let key = Draft(message: messageId, appends: appends), kept = (fields: draft, opened: opened)
            let answered: (Bool) -> Void = { [weak drafts = context.sessionDrafts] saved in drafts?[Refused.self][key] = saved ? nil : kept }
            if appends { context.sayIfRefused(engine.messages.appendTodoMessageItems(messageId: messageId, items: items), answered: answered) } else {
                context.editChecklist(message, to: Self.checklist(title, items, fields, completions: current.completions), answered: answered)
            }
        }
    }

    static func restored(_ draft: LoomRecord, kept: LoomRecord, opened: LoomRecord, appends: Bool) -> LoomRecord? {
        guard let document = try? LoomScreenSource.bundled(id: "poll.newtodo", bundle: .module).bundledDocument(),
              case let .record(result)? = Rules(document: document, trust: .app).run("reconcile", [.record(draft), .record(kept), .record(opened), .bool(appends)], reading: "result") else { return nil }
        return result
    }

    static func items(_ tasks: [Value], current: [TelegramMediaTodo.Item], appends: Bool) -> [TelegramMediaTodo.Item] {
        var used = Set(current.map(\.id)), next = max(0, used.max() ?? 0)
        return tasks.compactMap { task in
            guard case let .record(item) = task, let text = item["text"]?.asString else { return nil }
            let id: Int32
            if !appends, let existing = item["taskId"]?.asInt.flatMap(Int32.init(exactly:)) {
                guard used.contains(existing) else { return nil }
                id = existing
            } else {
                repeat { next = next == .max ? 1 : next + 1 } while !used.insert(next).inserted
                id = next
            }
            return .init(text: text, entities: ChatTextRecords.messageEntities(text, item["entities"]), id: id)
        }
    }

    static func checklist(_ title: String, _ items: [TelegramMediaTodo.Item], _ fields: LoomRecord, completions: [TelegramMediaTodo.Completion] = []) -> TelegramMediaTodo {
        var flags: TelegramMediaTodo.Flags = []
        if fields["othersCanComplete"]?.isTruthy == true { flags.insert(.othersCanComplete) }
        if fields["othersCanAdd"]?.isTruthy == true { flags.insert(.othersCanAppend) }
        return TelegramMediaTodo(flags: flags, text: title, textEntities: ChatTextRecords.messageEntities(title, fields["titleEntities"]), items: items, completions: completions.filter { done in items.contains { $0.id == done.id } })
    }

    private func payload(_ data: LoomRecord) -> PollAgentPayload? {
        guard let title = data["title"]?.asString, let tasks = data["tasks"]?.asList,
              ChatTextRecords.messageEntities(title, data["titleEntities"]).isEmpty else { return nil }
        let options = tasks.compactMap { task -> String? in
            guard case let .record(fields) = task, let text = fields["text"]?.asString,
                  ChatTextRecords.messageEntities(text, fields["entities"]).isEmpty else { return nil }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard options.count == tasks.count else { return nil }
        return PollAgentPayload(kind: "checklist", question: title.trimmingCharacters(in: .whitespacesAndNewlines), options: options, questionLimit: data["titleLimit"]?.asInt ?? 32, optionLimit: data["taskTextLimit"]?.asInt ?? 64)
    }
}
