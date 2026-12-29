import ChatCore; import Foundation
import TelegramCore
import LoomCore
import Strings
import TelegramTheme
import TelegramUtils
import ChatModeTypes

extension ChatServiceContent {
    mutating func topicText(_ action: TelegramMediaActionType) {
        let author = Value.string(authorName)
        let byAccount = Value.bool(authorId == context.peerId)
        switch action {
        case let .topicCreated(title, _, icon):
            appendTopic(["created": .bool(true), "title": .string(title), "icon": icon.map { .string("\($0)") } ?? .null])
        case let .topicEdited(components):
            let changes: [Value] = components.map { component in
                switch component {
                case let .title(title): return .record(["kind": .string("title"), "value": .string(title)])
                case let .iconFileId(icon): return .record(["kind": .string("icon"), "value": icon.map { .string("\($0)") } ?? .null])
                case let .isClosed(closed): return .record(["kind": .string("closed"), "value": .bool(closed)])
                case let .isHidden(hidden): return .record(["kind": .string("hidden"), "value": .bool(hidden)])
                }
            }
            appendTopic(["created": .bool(false), "changes": .list(changes), "author": author, "byAccount": byAccount])
        case let .todoCompletions(completed, incompleted):
            guard let (todoId, media) = repliedTodo() else { return }
            let plan = ChatServicePresentation.record("todo", [
                "append": .bool(false), "completed": .list(completed.map { .int(Int($0)) }),
                "incompleted": .list(incompleted.map { .int(Int($0)) }),
                "author": author, "byAccount": byAccount, "items": .list(Self.todoItemFacts(media.items))
            ])
            appendTodo(plan, todoId: todoId, items: media.items)
        case let .todoAppendTasks(tasks):
            guard let (todoId, media) = repliedTodo() else { return }
            let plan = ChatServicePresentation.record("todo", [
                "append": .bool(true), "author": author, "byAccount": byAccount,
                "title": .string(media.text), "items": .list(Self.todoItemFacts(tasks))
            ])
            appendTodo(plan, todoId: todoId, items: tasks)
        case let .pollOptionAppended(option), let .pollOptionDeleted(option):
            let added: Bool
            if case .pollOptionAppended = action { added = true } else { added = false }
            let plan = ChatServicePresentation.record("pollOption", ["added": .bool(added), "author": author, "option": .string(option.text)])
            guard let text = plan?["text"]?.asString, let optionText = plan?["option"]?.asString else { return }
            appendLinkingAuthor(text, color: grayTextColor, font: .normal(theme.fontSize))
            if let reply = message.replyAttribute, let pollMessage = message.associatedMessages[reply.messageId] {
                let range = composer.string.nsstring.range(of: optionText)
                let optionId = plan?["focusOption"]?.isTruthy == true ? option.opaqueIdentifier : nil
                linkServiceValue(range, messageId: pollMessage.id, pollOptionId: optionId)
            }
        default:
            break
        }
    }

    private func appendTopic(_ facts: [String: Value]) {
        guard let plan = ChatServicePresentation.record("topic", facts), let text = plan["text"]?.asString else { return }
        if plan["created"]?.isTruthy == true {
            appendLinkingAuthor(text, color: grayTextColor, font: .normal(theme.fontSize))
        } else {
            composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
        }
        if let icon = plan["icon"]?.asString.flatMap(Int64.init),
           let start = plan["iconStart"]?.asInt, let length = plan["iconLength"]?.asInt {
            let entity = MessageTextEntity(range: start..<(start + length), type: .CustomEmoji(stickerPack: nil, fileId: icon))
            composer.embedCustomEmoji([entity], associatedMedia: [:])
        }
        if plan["created"]?.isTruthy != true { linkAuthorName() }
    }

    private func repliedTodo() -> (EngineMessage.Id, TelegramMediaTodo)? {
        guard let reply = message.replyAttribute,
              let todo = message.associatedMessages[reply.messageId],
              let media = todo.media.first as? TelegramMediaTodo else { return nil }
        return (todo.id, media)
    }

    private func appendTodo(_ plan: LoomRecord?, todoId: EngineMessage.Id, items: [TelegramMediaTodo.Item]) {
        if let plan {
            let result = Self.decodeTodo(plan, items: items)
            composer.append(string: result.text, color: grayTextColor, font: .normal(theme.fontSize))
            if let range = result.valuesRange { linkServiceValue(range, messageId: todoId) }
            composer.embedCustomEmoji(result.entities, associatedMedia: [:])
        }
        linkAuthorName()
    }

    private func linkServiceValue(_ range: NSRange, messageId: EngineMessage.Id, pollOptionId: Data? = nil) {
        guard range.location != NSNotFound else { return }
        composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
            chatInteraction?.focusMessageId(nil, .init(messageId: messageId, string: nil, pollOptionId: pollOptionId), .CenterEmpty)
        }), for: range, color: grayTextColor)
        composer.setFont(LoomFont.medium(theme.fontSize), range: range)
    }

    private static func todoItemFacts(_ items: [TelegramMediaTodo.Item]) -> [Value] {
        items.enumerated().map { index, item in
            .record(["index": .int(index), "id": .int(Int(item.id)), "text": .string(item.text)])
        }
    }

    private static func decodeTodo(_ plan: LoomRecord, items: [TelegramMediaTodo.Item]) -> (text: String, valuesRange: NSRange?, entities: [MessageTextEntity]) {
        let text = plan["text"]?.asString ?? ""
        guard let start = plan["valuesStart"]?.asInt, let length = plan["valuesLength"]?.asInt else {
            return (text, nil, [])
        }
        var entities: [MessageTextEntity] = []
        for value in plan["positions"]?.asList ?? [] {
            guard case let .record(position) = value, let index = position["index"]?.asInt, items.indices.contains(index),
                  let offset = position["offset"]?.asInt else { continue }
            entities.append(contentsOf: items[index].entities.map {
                MessageTextEntity(range: ($0.range.lowerBound + offset)..<($0.range.upperBound + offset), type: $0.type)
            })
        }
        return (text, NSRange(location: start, length: length), entities)
    }
}
